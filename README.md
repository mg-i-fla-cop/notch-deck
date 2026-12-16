# NotchDeck

A macOS panel that drops down from the notch when the pointer rests on it, and closes when the pointer leaves.
On screens without a notch, touch the top edge at the centre. Italian or English, following the system.

## What is inside

- **Today**: next meetings (from macOS Calendar, with a Join button), focus timer, CPU and RAM, quick note.
- **Develop**: foreground command of each terminal, switches for your [HostsSwap](https://github.com/mg-i-roc-maz/hosts-swap) profiles, Claude and Codex usage limits, connect and disconnect for Tunnelblick, system VPNs (WireGuard app, IKEv2, L2TP) and wg-quick. Click a terminal to bring it to the front.

Switching a hosts profile or a wg-quick tunnel asks for an administrator password. The app checks for updates once a day and installs them on request.

## Install

Apple Silicon, macOS 14+. Download `NotchDeck-arm64.zip` from the latest release, unzip it and move the app to Applications.
The app is not notarized: the first time, open it from System Settings > Privacy & Security > Open Anyway.

macOS will ask for access to Calendar, to the Claude Code item in the Keychain and to control Tunnelblick and Terminal.

## Build

    xcode-select --install
    bash build.sh
