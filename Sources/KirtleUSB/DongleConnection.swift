// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AccessoryAccess
import Dispatch
import Foundation
import IOKit
import IOUSBHost

/// Exclusive use of one attached dongle.
///
/// IOUSBHost calls can block, so this actor runs on its own serial queue instead of the shared
/// thread pool. It sends standard USB requests only. Radio commands do not exist yet
/// (docs/adr/0004-clean-room-hardware-support.md).
actor DongleConnection {
    private let queue = DispatchSerialQueue(label: "KirtleUSB.DongleConnection")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let accessory: AAUSBAccessory
    private var sampleInterface: IOUSBHostInterface?

    init(accessory: AAUSBAccessory) {
        self.accessory = accessory
    }

    /// Opens the dongle and the interface that carries samples, and checks for its bulk input.
    func open() async throws(USBFailure) -> Dongle {
        let device: IOUSBHostDevice
        do { device = try await accessory.open(serviceQueue: nil) }
        catch { throw USBFailure(step: .openDevice, error: error) }

        if device.configurationDescriptor == nil {
            do { try device.__configure(withValue: 1, matchInterfaces: true) }
            catch { throw USBFailure(step: .configure, error: error) }
        }

        let service = try await sampleInterfaceService(of: device.ioService)
        defer { IOObjectRelease(service) }
        let interface: IOUSBHostInterface
        do { interface = try IOUSBHostInterface(__ioService: service, options: [], queue: nil, interestHandler: nil) }
        catch { throw USBFailure(step: .openInterface, error: error) }
        sampleInterface = interface

        guard interface.hasBulkInput else {
            throw USBFailure(step: .findSampleEndpoint, detail: "Interface 0 has no bulk input endpoint.")
        }
        return Dongle(id: accessory.registryID, name: device.ioService.productName ?? "RTL-SDR")
    }

    func close() async {
        sampleInterface?.destroy()
        sampleInterface = nil
        // Closing fails if the dongle is already gone, which leaves nothing to clean up.
        try? await accessory.close()
    }

    /// Interfaces appear a moment after a device is configured, so this waits up to two seconds.
    private func sampleInterfaceService(of device: io_service_t) async throws(USBFailure) -> io_service_t {
        for _ in 0..<20 {
            if let service = device.interface(number: 0) { return service }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        throw USBFailure(step: .findInterface, detail: "Interface 0 did not appear.")
    }
}

extension IOUSBHostInterface {
    fileprivate var hasBulkInput: Bool {
        var current: UnsafePointer<IOUSBDescriptorHeader>?
        while let endpoint = IOUSBGetNextEndpointDescriptor(configurationDescriptor, interfaceDescriptor, current) {
            if EndpointKind(address: endpoint.pointee.bEndpointAddress, attributes: endpoint.pointee.bmAttributes)
                == .bulkInput { return true }
            current = UnsafeRawPointer(endpoint).assumingMemoryBound(to: IOUSBDescriptorHeader.self)
        }
        return false
    }
}

/// Endpoint direction and type, as USB 2.0 section 9.6.6 encodes them.
enum EndpointKind: Equatable {
    case bulkInput
    case other

    init(address: UInt8, attributes: UInt8) {
        let isInput = address & 0x80 != 0
        let isBulk = attributes & 0x03 == 2
        self = isInput && isBulk ? .bulkInput : .other
    }
}

extension io_service_t {
    fileprivate var productName: String? { property("USB Product Name") as? String }

    fileprivate func property(_ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(self, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The child interface with this number. The caller releases it.
    fileprivate func interface(number: Int) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(self, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            if IOObjectConformsTo(child, "IOUSBHostInterface") != 0,
                child.property("bInterfaceNumber") as? Int == number
            {
                return child
            }
            IOObjectRelease(child)
        }
        return nil
    }
}
