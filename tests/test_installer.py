"""Offline entry-point tests; no real sudo, DNF, or service operations."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "mango_install.sh"
CATALOG = """mango noctalia kitty Thunar firefox google-noto-sans-cjk-fonts
xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk slurp
gnome-keyring gnome-keyring-pam
pipewire pipewire-libs pipewire-pulseaudio pipewire-alsa wireplumber
NetworkManager NetworkManager-wifi bluez polkit gvfs udisks2 xdg-user-dirs
xdg-utils xorg-x11-server-Xwayland mesa-dri-drivers python3 tuned tuned-ppd
mango-contrib dbus-tools mesa-vulkan-drivers alsa-utils pipewire-utils upower
thunar-volman tumbler gvfs-mtp gvfs-gphoto2 gvfs-smb file-roller
wlr-randr papirus-icon-theme adw-gtk3-theme google-noto-sans-fonts
google-noto-color-emoji-fonts jetbrains-mono-fonts dejavu-sans-mono-fonts
nano git unzip zip bash-completion libnotify"""
MOCK = r'''#!/usr/bin/env python3
import os, sys, tomllib
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ["CALLS"], "a") as f:
    print(name, *args, file=f)
if name == "sudo":
    if args == ["-v"]: sys.exit(0)
    if args[:3] == ["dnf", "-q", "repoquery"]:
        print(os.environ["CATALOG"].replace(" ", "\n"))
    elif args[:2] in (["dnf", "install"], ["dnf", "config-manager"], ["dnf", "--refresh"]):
        pass
    elif args[:2] == ["systemctl", "enable"]:
        pass
    else:
        sys.exit("Unexpected sudo operation")
elif name == "rpm":
    if args[:1] == ["-qa"]: sys.exit(0)
    if args in (["-q", "rpmfusion-free-release"], ["-q", "rpmfusion-nonfree-release"]):
        sys.exit(0)
    sys.exit(0 if args == ["-q", os.environ.get("POWER_MANAGER", "")] else 1)
elif name == "systemctl":
    if args[0] in ("list-unit-files", "list-units"):
        sys.exit(0)
    if args[0] in ("is-active", "is-enabled"):
        sys.exit(0 if args[0] == os.environ.get("NETWORKD") and
                 args[-1] == "systemd-networkd.service" else 1)
    sys.exit("Unexpected systemctl operation")
elif name == "noctalia":
    if args[:2] != ["config", "validate"]: sys.exit("Unexpected Noctalia invocation")
    with open(args[2], "rb") as f: tomllib.load(f)
    if os.environ.get("REJECT"): sys.exit("Simulated Noctalia schema error")
    print("Simulated validation warning")
elif name not in ("mango", "xdg-user-dirs-update", "gsettings", "kitty", "wpctl", "thunar", "slurp"):
    sys.exit("Unexpected executable")
'''


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        mock = self.bin / "mock"
        mock.write_text(MOCK)
        mock.chmod(0o755)
        for name in ("sudo", "rpm", "systemctl", "noctalia", "mango", "xdg-user-dirs-update",
                     "gsettings", "kitty", "wpctl", "thunar", "slurp"):
            (self.bin / name).symlink_to(mock)
        # Substitute only host-specific inspection paths in the entry point.
        os_release = self.root / "os-release"
        os_release.write_text('ID=fedora\nVERSION_ID=45\nPRETTY_NAME=Fedora\n')
        session = self.root / "mango.desktop"
        session.touch()
        (self.root / "systemd").mkdir()
        substitutions = {
            "/etc/os-release": str(os_release),
            "/run/systemd/system": str(self.root / "systemd"),
            "/run/ostree-booted": str(self.root / "ostree-booted"),
            "/etc/systemd/system/display-manager.service": str(self.root / "display-manager"),
            "/usr/share/wayland-sessions/mango.desktop": str(session),
        }
        script = SOURCE.read_text()
        for old, new in substitutions.items():
            self.assertIn(old, script)
            script = script.replace(old, new)
        self.script = self.root / "install.sh"
        self.script.write_text(script)
        self.calls = self.root / "calls"
        self.env = dict(os.environ, PATH=str(self.bin) + ":/usr/bin:/bin", HOME=str(self.home),
                        CALLS=str(self.calls), CATALOG=" ".join(CATALOG.split()))
        self.env.pop("XDG_CONFIG_HOME", None)

    def run_installer(self, *args, **env):
        result = subprocess.run(["bash", str(self.script), "--dm=tty", "--yes", *args],
                                env=dict(self.env, **env), capture_output=True, text=True)
        calls = self.calls.read_text() if self.calls.exists() else ""
        return result, calls

    def test_fresh(self):
        result, calls = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        packages = next(line for line in calls.splitlines() if line.startswith("sudo dnf install -y mango "))
        for package in ["slurp", "gnome-keyring", "gnome-keyring-pam", "tuned", "tuned-ppd"]:
            self.assertIn(package, packages.split())
        self.assertIn("sudo systemctl enable tuned.service tuned-ppd.service", calls)
        self.assertIn("sudo systemctl enable --now NetworkManager.service", calls)
        self.assertIn("noctalia config validate", calls)
        self.assertIn("Simulated validation warning", result.stdout)
        self.assertIn("org.freedesktop.impl.portal.Secret=gnome-keyring",
                      (self.home / ".config/xdg-desktop-portal/mango-portals.conf").read_text())

    def test_preserve_networkd_and_power_manager(self):
        for networkd, power in [("is-active", "power-profiles-daemon"), ("is-enabled", "tlp-pd")]:
            with self.subTest(networkd=networkd):
                self.calls.write_text("")
                result, calls = self.run_installer(NETWORKD=networkd, POWER_MANAGER=power)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertNotIn("sudo systemctl enable --now NetworkManager.service", calls)
                self.assertNotIn("sudo systemctl enable tuned.service", calls)
                packages = next(line for line in calls.splitlines() if line.startswith("sudo dnf install -y mango "))
                self.assertNotIn("tuned-ppd", packages.split())

    def test_preview_has_no_mutating_commands(self):
        result, calls = self.run_installer("--check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("slurp", result.stdout)
        self.assertNotIn("sudo dnf install", calls)
        self.assertNotIn("sudo dnf config-manager", calls)
        self.assertNotIn("sudo systemctl enable", calls)
        self.assertFalse((self.home / ".config").exists())

    def test_missing_required_slurp(self):
        result, calls = self.run_installer("--check", CATALOG=self.env["CATALOG"].replace(" slurp", ""))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing required packages: slurp", result.stdout)
        self.assertNotIn("sudo dnf install", calls)

    def test_shared_umbriel_clipboard_conflict_stops_before_packages(self):
        sibling = self.home / ".config/noctalia/90-umbriel-install.toml"
        sibling.parent.mkdir(parents=True)
        sibling.write_text("[shell]\nclipboard_enabled = true\n")
        result, calls = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("shell.clipboard_enabled", result.stdout)
        self.assertNotIn("sudo dnf", calls)
        self.assertEqual(sibling.read_text(), "[shell]\nclipboard_enabled = true\n")

    def test_shared_umbriel_clipboard_matches(self):
        sibling = self.home / ".config/noctalia/90-umbriel-install.toml"
        sibling.parent.mkdir(parents=True)
        sibling.write_text("[shell]\nclipboard_enabled = true\n")
        result, calls = self.run_installer("--clipboard")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(sibling.read_text(), "[shell]\nclipboard_enabled = true\n")

    def test_rejected_schema_preserves_settings(self):
        existing = self.home / ".config/mango/config.conf"
        existing.parent.mkdir(parents=True)
        existing.write_text("original\n")
        result, calls = self.run_installer(REJECT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Noctalia rejected the staged configuration", result.stdout)
        self.assertEqual(existing.read_text(), "original\n")
        self.assertNotIn("sudo systemctl enable", calls)
        self.assertFalse((self.home / ".local/state/mango-install/latest").exists())


if __name__ == "__main__":
    unittest.main()
