# User guide

Live mono FM is built for the Airspy Mini, R2 and HF+ Discovery. It has not yet been tried with a real radio. The RTL-SDR Blog V4 can be opened but cannot receive in this version.

## Attach your radio

macOS lets you choose which app may use a USB accessory. You make that choice from the menu bar.

1. Open Kirtle SDR. The window says **Attach Your Radio**.
2. Plug the radio into your Mac.
3. Click the USB accessory icon in the menu bar, at the top of the screen.
4. Find your radio in the list. The RTL-SDR Blog V4 appears as **Blog V4**.
5. Choose to attach it to **Kirtle SDR**.

The window shows the radio’s name. For a V4 it says **Blog V4 Is Connected**.

Only one app can use the radio at a time. While it is attached to Kirtle SDR, other apps can't use it.

In our tests, the V4 attached again by itself when the app was reopened. We haven't tested whether that also happens after you unplug it or restart your Mac. If it doesn't, repeat steps 3 to 5.

## Try an FM station

1. Enter a frequency from 76.0 to 108.0 MHz in steps of 0.05 MHz. Use your Mac’s decimal separator. The starting station is 98.5 MHz. Press Return to tune, or use the minus and plus buttons to move 0.1 MHz at a time.
2. Choose **Americas, South Korea** for 75 µs de-emphasis or **Everywhere else** for 50 µs. The first option is selected initially in the US, Canada, Mexico and South Korea.
3. Click **Listen**. Changing the station or region restarts the radio, so expect a brief gap. Click **Stop** to silence it.
4. On the Mini and R2, gain starts at 10 on a scale of 0 to 21. Lower it if the signal is too strong. The HF+ has automatic gain only. Signal level is shown in dBFS, relative to full scale.

The app never turns on antenna power (the bias tee). It requests power off when opening a Mini or R2. On the HF+ it leaves power alone and cannot tell whether another program left it on.

A strong station 400 kHz below your station may leak through on the HF+. The R2 uses an experimental 2.5 MHz rate if 3 MHz is unavailable. Both need hardware testing.

Settings are forgotten when you quit. Choose **Help > Acknowledgements** for license notices.

## Detach your radio

Quit Kirtle SDR, or unplug the radio. macOS also detaches it when you log out or switch to another user, and attaches it again when you come back.

## If something goes wrong

**The window still says Attach Your Radio.**
Check that the radio is plugged in, then repeat steps 3 to 5. If you use a USB hub, try plugging the radio straight into the Mac.

**The USB accessory icon is not in the menu bar.**
Keep Kirtle SDR open and plug the radio in again. If your menu bar is full, quit another menu bar app to make room.

**Some sound was lost.**
The app missed samples or dropped audio. The warning lasts five seconds. Brief skips are possible because the radio and Mac have separate clocks.

**The radio stopped sending.**
No samples arrived for two seconds. Check the USB connection, then choose **Try Again**.

**The window says The Radio Can’t Be Used.**
Quit any other radio app, then click **Try Again**. If that doesn't help, unplug the radio, plug it in and attach it again.

If it still fails, [open an issue](https://github.com/dwenger/kirtle-sdr/issues) with the small text from the window, your macOS version and the radio's model.
