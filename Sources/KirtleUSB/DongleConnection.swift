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
/// thread pool. Radio identities and endpoints come from spec 2, section 4.
actor DongleConnection: RadioLink {
    private let queue = DispatchSerialQueue(label: "KirtleUSB.DongleConnection")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let accessory: AAUSBAccessory
    private var sampleInterface: IOUSBHostInterface?

    private var device: IOUSBHostDevice?
    private var pipe: IOUSBHostPipe?
    private var buffers: [Int: NSMutableData] = [:]
    private var timer: Task<Void, Never>?
    let transfers = Transfers()
    nonisolated let family: Family

    init?(accessory: AAUSBAccessory) {
        let data = accessory.deviceDescriptorData
        guard data.count >= MemoryLayout<IOUSBDeviceDescriptor>.size else { return nil }
        let descriptor = data.withUnsafeBytes { $0.loadUnaligned(as: IOUSBDeviceDescriptor.self) }
        guard let family = Family(vendor: Int(descriptor.idVendor), product: Int(descriptor.idProduct)) else {
            return nil
        }
        self.family = family
        self.accessory = accessory
    }

    /// Opens the dongle and the interface that carries samples, and checks for its bulk input.
    func open() async throws(USBFailure) -> Dongle {
        let device: IOUSBHostDevice
        do { device = try await accessory.open(serviceQueue: nil) }
        catch { throw USBFailure(step: .openDevice, error: error) }

        self.device = device
        guard let descriptor = device.deviceDescriptor?.pointee,
              family.identity == (Int(descriptor.idVendor), Int(descriptor.idProduct)) else {
            throw USBFailure(step: .unsupported, detail: String(localized: .identity))
        }
        if device.configurationDescriptor?.pointee.bConfigurationValue != 1 {
            do { try device.__configure(withValue: 1, matchInterfaces: true) }
            catch { throw USBFailure(step: .configure, error: error) }
        }

        let service = try await sampleInterfaceService(of: device.ioService)
        defer { IOObjectRelease(service) }
        let interface: IOUSBHostInterface
        // The framework gets its own queue for completions. Apple warns that destroying from a completion
        // deadlocks, and this actor destroys the interface from its own queue.
        do { interface = try IOUSBHostInterface(__ioService: service, options: [], queue: nil, interestHandler: nil) }
        catch { throw USBFailure(step: .openInterface, error: error) }
        sampleInterface = interface

        if let setting = family.alternateSettingToSelect {
            do { try interface.selectAlternateSetting(setting) }
            catch { throw USBFailure(String(localized: .alternate), error) }
        }
        guard interface.hasBulkInput(address: family == .v4 ? nil : 0x81) else {
            throw USBFailure(step: .findSampleEndpoint, detail: String(localized: .endpoint))
        }
        if family != .v4 {
            do { pipe = try interface.copyPipe(withAddress: 0x81) }
            catch { throw USBFailure(String(localized: .endpoint), error) }
        }
        return try prepare(id: accessory.registryID, name: device.ioService.productName)
    }

    func close() async {
        // A detach supersedes stop errors. The interface must still be released.
        try? await stop()
        destroy()
        try? await accessory.close()
        device = nil
    }

    func control(_ request: Control) throws -> [UInt8] {
        guard family != .v4 else { throw USBFailure(.unsupportedCommand) }
        guard let device else { throw USBFailure(.deviceClosed) }
        let setup = IOUSBDeviceRequest(bmRequestType: request.direction, bRequest: request.number,
                                       wValue: request.value, wIndex: request.index, wLength: UInt16(request.length))
        let data = request.length == 0 ? nil : try Self.fixedLength(device.ioData(withCapacity: request.length), request.length)
        if let data { UnsafeMutableRawBufferPointer(start: data.mutableBytes, count: data.length).copyBytes(from: request.payload) }
        var count = 0
        try device.__send(setup, data: data, bytesTransferred: &count, completionTimeout: 0.5)
        guard count == request.length else { throw USBFailure(.shortTransfer) }
        guard request.direction == 0xc0, let data else { return [] }
        return Array(UnsafeRawBufferPointer(start: data.bytes, count: count))
    }

    static var clearHaltRequest: IOUSBDeviceRequest {
        IOUSBDeviceRequest(bmRequestType: 0x02, bRequest: 1, wValue: 0, wIndex: 0x81, wLength: 0)
    }

    func clearHalt() throws {
        guard let device else { throw USBFailure(.deviceClosed) }
        guard let pipe else { throw USBFailure(.endpointClosed) }
        try pipe.clearStall()
        try device.__send(Self.clearHaltRequest, data: nil, bytesTransferred: nil, completionTimeout: 0.5)
    }

    func submit(_ slot: Int, size: Int) throws {
        guard let pipe, let sampleInterface else { throw USBFailure(.endpointClosed) }
        let buffer = try buffers[slot] ?? Self.fixedLength(sampleInterface.ioData(withCapacity: size), size)
        buffers[slot] = buffer
        try pipe.enqueueIORequest(with: buffer, completionTimeout: 0) { [weak self] status, count in
            // Hand over to the actor's queue, in order, before any abort or destroy.
            self?.queue.async { [weak self] in
                self?.assumeIsolated { $0.completed(slot, status: status, count: count) }
            }
        }
    }

    /// IOUSBHostObject.h: changing the length of one of these buffers throws an exception, which
    /// would end the app. Check it instead.
    static func fixedLength(_ buffer: NSMutableData, _ length: Int) throws -> NSMutableData {
        guard buffer.length == length else { throw USBFailure(.bufferSize) }
        return buffer
    }

    func copyBytes(_ slot: Int, count: Int) -> [UInt8] {
        guard let buffer = buffers[slot], buffer.length == count else { return [] }
        return Array(UnsafeRawBufferPointer(start: buffer.bytes, count: count))
    }

    func abort() throws {
        guard let pipe else { throw USBFailure(.endpointClosed) }
        try pipe.__abort(with: .asynchronous)
    }

    func destroy() {
        transfers.destroyed = true
        sampleInterface?.destroy()
        buffers.removeAll()
        pipe = nil
        sampleInterface = nil
    }

    func arm(after delay: Duration, _ action: @escaping @Sendable () async -> Void) {
        disarm()
        timer = Task {
            do { try await Task.sleep(for: delay) } catch { return }
            await action()
        }
    }

    func disarm() {
        timer?.cancel()
        timer = nil
    }

    /// Interfaces appear a moment after a device is configured, so this waits up to two seconds.
    private func sampleInterfaceService(of device: io_service_t) async throws(USBFailure) -> io_service_t {
        for _ in 0..<20 {
            if let service = device.interface(number: 0) { return service }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        throw USBFailure(step: .findInterface, detail: String(localized: .missing))
    }
}

extension IOUSBHostInterface {
    fileprivate func hasBulkInput(address: UInt8?) -> Bool {
        var current: UnsafePointer<IOUSBDescriptorHeader>?
        while let endpoint = IOUSBGetNextEndpointDescriptor(configurationDescriptor, interfaceDescriptor, current) {
            if address == nil || address == endpoint.pointee.bEndpointAddress,
               EndpointKind(address: endpoint.pointee.bEndpointAddress, attributes: endpoint.pointee.bmAttributes)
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
