# Fedora Mango

A single-script installer for a complete, lightweight MangoWM Wayland desktop with Noctalia Shell on Fedora 45 Minimal.

## Requirements

- A booted Fedora Linux 45 RPM-based installation (not an Atomic edition).
- A regular user account with sudo access.
- A working internet connection and Fedora package repositories.
- A Wayland-compatible graphics setup.

> **Testing status:** Bash syntax, generated configuration syntax, package selection and simulated repository setup and desktop configuration restoration have been checked. A live Fedora 45 installation, privileged login-manager rollback and graphical login have not yet been verified. Test in a virtual machine first.

## Desktop components

| Component | Software |
|---|---|
| Compositor | MangoWM |
| Desktop shell | Noctalia (bar, launcher, control center, wallpaper, notifications, clipboard, screenshots, idle and lock screen) |
| Terminal | Kitty |
| File manager | Thunar |
| Audio | PipeWire, WirePlumber, Noctalia audio controls |
| Network and Bluetooth | NetworkManager (existing systemd-networkd preserved), BlueZ, Noctalia controls |
| Security | SELinux, Noctalia Polkit agent and lock screen |
| Screenshots | Noctalia region and full-desktop capture |
| Clipboard | Noctalia; history opt-in with `--clipboard` |
| Fonts | Google Noto Sans CJK (Chinese, Japanese, Korean), Noto Sans, Noto Color Emoji |
| Repositories | Fedora and RPM Fusion Free/Nonfree |
| Integration | XWayland, XDG portals, slurp output picker, GNOME Keyring, GVFS |
| Power profiles | TuneD + tuned-ppd unless power-profiles-daemon or TLP is already present |
| Theme | Dark Noctalia shell; Catppuccin Mocha-inspired MangoWM and Kitty colors |

## Quick start

Clone the repository and preview package availability. The check refreshes metadata from currently enabled repositories without installing release RPMs or enabling repositories:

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

Approve RPM Fusion setup and select the login manager when prompted. Press Enter for greetd + tuigreet. After a successful installation, reboot when ready:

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

The default installation focuses on a complete minimal desktop with Firefox, a file manager, networking, Bluetooth audio, notifications, screen locking and desktop integration. Office, disk utility, calculator and PDF reader packages are not installed by this script. Optional applications and Flatpak are available with `--extras`; clipboard history requires `--clipboard` for fresh configurations. Existing Noctalia GUI settings can override file defaults. The installer installs missing RPM Fusion Free/Nonfree release packages and enables their main and updates repositories. RPM Fusion setup does not install proprietary drivers or replace multimedia codecs automatically.

| Flag | Purpose |
|---|---|
| `--extras` | Optional Flatpak/Flathub, Mousepad, MPV, imv, btop and Fastfetch |
| `--clipboard` | Enable persistent clipboard history; it may store sensitive data |
| `--check` | Refresh metadata and preview packages without modifying repository settings |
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
| Super + T | Terminal |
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
| Super + S | Noctalia control center |
| Super + comma | Noctalia settings |
| Super + W | Wallpaper picker |
| Super + L | Lock screen |
| Super + Shift + R | Reload configuration |
| Super + Shift + Q | Exit session |
| Print | Save selected region |
| Super + Print | Save all monitors |
| Super + V | Clipboard history, if enabled |
| Super + F1 | Shortcut reference |

## Configuration

User settings are generated under `~/.config/` for MangoWM, Noctalia (v5 TOML), Kitty and XDG desktop portals. Existing managed files are backed up. Noctalia's GUI-managed settings in `~/.local/state/noctalia/settings.toml` take precedence; check Security and Clipboard if migrating an existing Noctalia profile.

Use Super + W to choose a wallpaper. Both screenshot shortcuts save to `~/Pictures/Screenshots/`. Noctalia replaces the previous shell utilities and their startup commands. The installer checks the staged configuration with Noctalia’s own validator and Mango’s parser before publishing desktop files. Existing power management settings are not rewritten. TuneD services are enabled for the next boot if appropriate. When systemd-networkd is active or enabled, the installer does not explicitly enable or start NetworkManager; package installation may still apply Fedora’s service presets. Existing RPMs are deliberately not uninstalled, so other sessions and recovery configurations remain usable. Log out and back in after upgrading.

## Recovery and troubleshooting

Run `python3 tests/test_installer.py` as a regular user to exercise package selection, service guards, portal routing and validation failures with mocked DNF/systemd/desktop commands. It does not install packages or start real services.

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

These recovery commands do not uninstall RPM packages or disable RPM Fusion. To diagnose session problems, check:

```sh
journalctl -b -p warning
journalctl --user -b
wpctl status
sudo ausearch -m AVC -ts boot
```

Keep SELinux enabled. Test Noctalia screen locking, password unlocking, Polkit prompts and suspend/resume after the first login. For shell issues, inspect `~/.cache/noctalia/noctalia.log`.

## Upstream documentation

- [MangoWM](https://mangowm.github.io/)
- [Fedora Linux](https://fedoraproject.org/)
- [Noctalia Shell](https://docs.noctalia.dev/noctalia/)
- [RPM Fusion](https://rpmfusion.org/Configuration)
- [Tuigreet](https://github.com/tuigreet/tuigreet)
- [Ly](https://github.com/fairyglade/ly)

This is an independent Fedora desktop setup project, not an official Fedora or MangoWM distribution.
