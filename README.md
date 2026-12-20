# Fedora Mango

A single-script installer for a complete, lightweight MangoWM Wayland desktop on Fedora 45 Minimal.

## Requirements

- A booted Fedora Linux 45 RPM-based installation (not an Atomic edition).
- A regular user account with sudo access.
- A working internet connection and Fedora package repositories.
- A Wayland-compatible graphics setup.

> **Testing status:** Bash syntax, generated configuration syntax and simulated desktop configuration restoration have been checked. A live Fedora 45 installation, privileged login-manager rollback and graphical login have not yet been verified. Test in a virtual machine first.

## Desktop components

| Component | Software |
|---|---|
| Compositor | MangoWM |
| Bar | Waybar |
| Launcher | Fuzzel |
| Terminal | Kitty |
| File manager | Thunar |
| Notifications | SwayNotificationCenter |
| Wallpaper | swaybg |
| Audio | PipeWire, WirePlumber, Pavucontrol |
| Network and Bluetooth | NetworkManager, Blueman |
| Security | SELinux, LXQt Polkit agent, swaylock, swayidle |
| Screenshots | Grim, Slurp |
| Clipboard | wl-clipboard; optional Cliphist history |
| Integration | XWayland, XDG portals, GVFS |
| Theme | Catppuccin Mocha-inspired configuration |

## Quick start

Clone the repository and preview package availability:

```sh
git clone https://github.com/gary21828/fedora_mango.git
cd fedora_mango
chmod +x mango_install.sh
./mango_install.sh --dm=tuigreet --check
```

Install the desktop as your normal user:

```sh
./mango_install.sh
```

Select the login manager when prompted. Press Enter for greetd + tuigreet. After a successful installation, reboot when ready:

```sh
sudo reboot
```

## Login manager options

| Option | Description |
|---|---|
| `--dm=tuigreet` | greetd with Tuigreet (default) |
| `--dm=ly` | Ly terminal login |
| `--dm=sddm` | SDDM graphical login |
| `--dm=tty` or `--tty` | Manual login; launch with `mango` |

The installer preserves an existing configured login manager. It does not stop an active display manager or automatically reboot.

## Additional options

The default installation focuses on a complete minimal desktop with Firefox, a file manager, networking, Bluetooth audio, notifications, screen locking and desktop integration. Office, disk utility, calculator and PDF reader packages are not installed by this script. Optional applications and Flatpak are available with `--extras`; clipboard history requires `--clipboard`. No third-party package repositories are enabled automatically.

| Flag | Purpose |
|---|---|
| `--extras` | Optional Flatpak/Flathub, Mousepad, MPV, imv, btop, Gammastep and Fastfetch |
| `--clipboard` | Enable persistent clipboard history; it may store sensitive data |
| `--check` | Refresh package metadata and preview dependencies |
| `--yes` | Accept installation confirmations |
| `--restore` | Restore the last backed-up user desktop configuration |
| `--restore-login` | Restore backed-up login manager settings and boot target |
| `--help` | Show usage |

Example unattended installation:

```sh
./mango_install.sh --dm=tuigreet --yes
```

## Keyboard shortcuts

Super is typically the Windows key.

| Shortcut | Action |
|---|---|
| Super + Enter | Terminal |
| Super + D | Application launcher |
| Super + E | File manager |
| Super + B | Firefox |
| Super + Q | Close window |
| Super + arrows | Focus window |
| Super + Shift + arrows | Move window |
| Super + 1–9 | Switch workspace |
| Super + Shift + 1–9 | Move window to workspace |
| Super + Tab | Cycle layout |
| Super + O | Overview |
| Super + F | Fullscreen |
| Super + Space | Toggle floating |
| Super + N | Notifications |
| Super + L | Lock screen |
| Super + Shift + R | Reload configuration |
| Super + Shift + Q | Exit session |
| Print | Copy selected region |
| Super + Print | Save screenshot |
| Super + V | Clipboard history, if enabled |
| Super + F1 | Shortcut reference |

## Configuration

User settings are generated under `~/.config/` for MangoWM, Waybar, Fuzzel, Kitty, swaylock and XDG desktop portals. Existing managed files are backed up.

To change the wallpaper, place an image at `~/Pictures/Wallpapers/wallpaper.jpg` and restart the session. Screenshots are saved in `~/Pictures/Screenshots/`.

## Recovery and troubleshooting

Installation logs and user backups are in `~/.local/state/mango-install/`. The separate root-owned login recovery record is in `/var/lib/mango-install/login/`.

If desktop settings are broken:

```sh
./mango_install.sh --restore
```

If graphical login fails, switch to a text console (Ctrl + Alt + F3), log in, and run:

```sh
./mango_install.sh --restore-login
sudo reboot
```

These recovery commands do not uninstall RPM packages. To diagnose session problems, check:

```sh
journalctl -b -p warning
journalctl --user -b
wpctl status
sudo ausearch -m AVC -ts boot
```

Keep SELinux enabled. Test screen locking and unlocking after the first login.

## Upstream documentation

- [MangoWM](https://mangowm.github.io/)
- [Fedora Linux](https://fedoraproject.org/)
- [Waybar](https://github.com/Alexays/Waybar)
- [Tuigreet](https://github.com/tuigreet/tuigreet)
- [Ly](https://github.com/fairyglade/ly)

This is an independent Fedora desktop setup project, not an official Fedora or MangoWM distribution.
