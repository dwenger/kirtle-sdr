# User guide

Kirtle SDR 0.1.0 can open your dongle but cannot receive radio yet.

## Attach your dongle

macOS lets you choose which app may use a USB accessory. You make that choice from the menu bar.

1. Open Kirtle SDR. The window says **Attach Your Dongle**.
2. Plug the dongle into your Mac.
3. Click the USB accessory icon in the menu bar, at the top of the screen.
4. Find your dongle in the list. The RTL-SDR Blog V4 appears as **Blog V4**.
5. Choose to attach it to **Kirtle SDR**.

The window then says **Blog V4 Is Connected**.

Only one app can use the dongle at a time. While it is attached to Kirtle SDR, other apps can't use it.

In our tests, the dongle attached again by itself when the app was reopened. We haven't tested whether that also happens after you unplug it or restart your Mac. If it doesn't, repeat steps 3 to 5.

## Detach your dongle

Quit Kirtle SDR, or unplug the dongle. macOS also detaches it when you log out or switch to another user, and attaches it again when you come back.

## If something goes wrong

**The window still says Attach Your Dongle.**
Check that the dongle is plugged in, then repeat steps 3 to 5. If you use a USB hub, try plugging the dongle straight into the Mac.

**The USB accessory icon is not in the menu bar.**
Keep Kirtle SDR open and plug the dongle in again. If your menu bar is full, quit another menu bar app to make room.

**The window says The Dongle Can't Be Used.**
Quit any other radio app, then click **Try Again**. If that doesn't help, unplug the dongle, plug it in and attach it again.

If it still fails, [open an issue](https://github.com/dwenger/kirtle-sdr/issues) with the small text from the window, your macOS version and the dongle's model.
