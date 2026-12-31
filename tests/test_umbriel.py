"""Offline Umbriel entry-point tests with disposable paths and strict tool stubs."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import tomllib
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "umbriel_install.sh"
CATALOG = """umbriel luciole ghostty noctalia firefox google-noto-sans-cjk-fonts
xdg-desktop-portal xdg-desktop-portal-umbriel xdg-desktop-portal-gtk gnome-keyring
gnome-keyring-pam pipewire pipewire-libs pipewire-pulseaudio pipewire-alsa
wireplumber NetworkManager NetworkManager-wifi bluez polkit gvfs udisks2
xdg-user-dirs xdg-utils xorg-x11-server-Xwayland mesa-dri-drivers python3
dbus-tools mesa-vulkan-drivers alsa-utils pipewire-utils upower gvfs-mtp
gvfs-gphoto2 gvfs-smb gvfs-nfs papirus-icon-theme adw-gtk3-theme
google-noto-sans-fonts google-noto-color-emoji-fonts jetbrains-mono-fonts
dejavu-sans-mono-fonts nano git unzip zip bash-completion libnotify
tuned tuned-ppd greetd greetd-selinux noctalia-greeter policycoreutils"""
MOCK = r'''#!/usr/bin/python3
import os, sys, json, tomllib, subprocess
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
root = Path(os.environ["FIXTURE"])
with open(os.environ["CALLS"], "a") as f:
    print(name, *args, file=f)
def exit_if(condition):
    sys.exit(0 if condition else 1)
if name == "sudo":
    if args == ["-v"]: sys.exit(0)
    if args[0] == "dnf":
        if "--nogpgcheck" in args: sys.exit("Signature checks must stay enabled")
        if "repoquery" in args: print(os.environ["CATALOG"].replace(" ", "\n"))
        elif "install" in args:
            if "terra-release" in args and os.environ.get("REJECT_SIGNATURE"): sys.exit(1)
            if args[-1] == "python3" and os.environ.get("BOOTSTRAP_PYTHON"):
                (root / "bin/python3").symlink_to("/usr/bin/python3")
            if "umbriel" in args and os.environ.get("CHANGE_GREETER"):
                (root / "greetd/config.toml").write_text('[default_session]\ncommand = "other-greeter"\nuser = "greeter"\n')
            if "umbriel" in args and os.environ.get("NETWORKD_LATE"):
                (root / "networkd").touch()
        elif "config-manager" in args or "makecache" in args: pass
        else: sys.exit("Unexpected DNF operation")
    elif args[0] == "systemctl":
        if args[1] not in ("enable", "disable", "set-default"): sys.exit("Unexpected privileged service operation")
    elif args[0] == "bash":
        script = sys.stdin.read()
        if not all(arg.startswith(str(root)) or arg in ("greetd.service", "1", "0", "") or "tuigreet" in arg
                   for arg in args[3:]):
            sys.exit("Unexpected backup or recovery target")
        if "/var/lib/" in script or "/etc/greetd/" in script:
            sys.exit("Unsafe fixture shell paths")
        sys.exit(subprocess.run(["/bin/bash", *args[1:]], input=script, text=True).returncode)
    elif args[0] == "python3":
        if args[1] == "-c":
            if str(root / "greetd/config.toml") not in args[2]: sys.exit("Unexpected Python command")
            sys.exit(subprocess.run(["/usr/bin/python3", *args[1:]]).returncode)
        elif args[1] == "-":
            script = sys.stdin.read()
            if "/etc/greetd/" in script or not args[3].startswith(str(root)): sys.exit("Unsafe fixture Python paths")
            if os.environ.get("CHANGE_AFTER_BACKUP"):
                (root / "greetd/config.toml").write_text('[default_session]\ncommand = "new-greeter"\nuser = "greeter"\n')
            sys.exit(subprocess.run(["/usr/bin/python3", *args[1:]], input=script, text=True).returncode)
        else: sys.exit("Unexpected privileged Python operation")
    elif args[0] == "test":
        if not args[-1].startswith(str(root)): sys.exit("Unsafe test target")
        sys.exit(subprocess.run(["/usr/bin/test", *args[1:]]).returncode)
    elif args[0] == "env":
        if args != ["env", "GREETER_USER=greeter", str(root / "noctalia-greeter-apply-appearance"), "--setup-system"]:
            sys.exit("Unexpected setup helper")
        if os.environ.get("FAIL_GREETER_SETUP"): sys.exit(1)
    elif args[0] == "stat":
        if args[-1] != str(root / "noctalia-state"): sys.exit("Unexpected stat path")
        print("greeter" if args[2] == "%U" else "750")
    elif args[0] == "restorecon":
        if not args[-1].startswith(str(root)): sys.exit("Unsafe restorecon target")
    else:
        sys.exit("Unexpected sudo operation")
elif name == "rpm":
    if args[:1] == ["-qa"]: sys.exit(0)
    if args == ["-ql", "luciole"]: print(root / "applications/luciole.desktop")
    elif args[:1] == ["-qf"]: print("distribution-gpg-keys", end="")
    elif args == ["-V", "distribution-gpg-keys"]: exit_if(not os.environ.get("KEY_MODIFIED"))
    elif args in (["-q", "rpmfusion-free-release"], ["-q", "rpmfusion-nonfree-release"]): sys.exit(0)
    elif args == ["-q", "terra-release"]: exit_if(not os.environ.get("FRESH_TERRA"))
    else: exit_if(args == ["-q", os.environ.get("POWER_MANAGER", "")])
elif name == "systemctl":
    if args[0] in ("list-unit-files","list-units"):
        if os.environ.get("GREETD"):
            print("greetd.service enabled" if args[0] == "list-unit-files" else "greetd.service loaded active running")
    elif args[0] in ("is-active","is-enabled"):
        if args[-1] == "greetd.service": exit_if(os.environ.get("GREETD"))
        exit_if(args[-1] == "systemd-networkd.service" and
                (args[0] == os.environ.get("NETWORKD") or (root / "networkd").exists()))
    elif args[0] == "get-default": print("multi-user.target")
    elif args[0] in ("cat", "disable", "enable", "set-default"): pass
    else: sys.exit("Unexpected systemctl operation")
elif name == "noctalia":
    if args[:2] != ["config", "validate"]: sys.exit("Unexpected Noctalia invocation")
    with open(args[2], "rb") as f: tomllib.load(f)
    if os.environ.get("REJECT"): sys.exit("Simulated Noctalia schema error")
    print("Simulated validation warning")
elif name == "umbriel":
    if args[:3] != ["config", "validate", "-c"]: sys.exit("Unexpected Umbriel invocation")
    with open(args[3], "rb") as f: tomllib.load(f)
elif name == "id":
    if args == ["-u", "greeter"]: print("1000")
    elif args != ["greeter"]: sys.exit("Unexpected id call")
elif name == "restorecon":
    if not args[-1].startswith(str(root)): sys.exit("Unexpected restorecon path")
elif name not in ("ghostty", "start-umbriel", "luciole", "wpctl", "xdg-user-dirs-update", "gsettings"):
    sys.exit("Unexpected executable")
'''


class UmbrielTests(unittest.TestCase):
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
        for name in ("sudo", "rpm", "systemctl", "noctalia", "umbriel", "ghostty",
                     "start-umbriel", "luciole", "wpctl", "xdg-user-dirs-update", "gsettings",
                     "restorecon", "id"):
            (self.bin / name).symlink_to(mock)
        for name in ("bash", "tee", "mktemp", "sort", "dirname", "basename", "grep", "mkdir",
                     "cat", "install", "cmp", "cp", "touch", "find", "mv", "rm", "readlink", "python3"):
            exe = shutil.which(name)
            self.assertIsNotNone(exe)
            (self.bin / name).symlink_to(exe)
        def file(path, content=""):
            p = self.root / path
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content)
            return p
        self.greetd = file("greetd/config.toml", '[terminal]\nvt = 3\n[default_session]\ncommand = "tuigreet --cmd mango"\nuser = "greeter"\n')
        self.original_greetd = self.greetd.read_text()
        self.key = file("terra-key", "fixture signing key")
        file("os-release", 'ID=fedora\nVERSION_ID=45\nPRETTY_NAME=Fedora\n')
        file("umbriel.desktop")
        file("umbriel.toml", '[keybinds]\n"Mod+Return" = "spawn kitty"\n')
        file("applications/luciole.desktop", '[Desktop Entry]\nMimeType=inode/directory;\n')
        file("umbriel-portals.conf", '[preferred]\ndefault=umbriel;gtk\norg.freedesktop.impl.portal.FileChooser=luciole;gtk\n')
        file("noctalia-greeter-session").chmod(0o755)
        file("noctalia-greeter-apply-appearance").chmod(0o755)
        (self.root / "systemd").mkdir()
        substitutions = {
            "/etc/os-release": "os-release",
            "/run/systemd/system": "systemd",
            "/run/ostree-booted": "ostree-booted",
            "/etc/systemd/system/display-manager.service": "display-manager",
            "/usr/share/wayland-sessions/umbriel.desktop": "umbriel.desktop",
            "/usr/share/umbriel/config.toml": "umbriel.toml",
            "/usr/share/applications": "applications",
            "/usr/share/xdg-desktop-portal/umbriel-portals.conf": "umbriel-portals.conf",
            "/usr/share/distribution-gpg-keys/terra/RPM-GPG-KEY-terra45": "terra-key",
            "/var/lib/umbriel-install": "login-state",
            "/etc/greetd/config.toml": "greetd/config.toml",
            "/var/lib/noctalia-greeter": "noctalia-state",
            "/usr/bin/noctalia-greeter-apply-appearance": "noctalia-greeter-apply-appearance",
        }
        script = SOURCE.read_text()
        for old, new in substitutions.items():
            self.assertIn(old, script)
            script = script.replace(old, str(self.root / new))
        script = script.replace('[[ -x /usr/bin/noctalia-greeter-session ]]',
                                f'[[ -x {self.root}/noctalia-greeter-session ]]')
        self.script = self.root / "install.sh"
        self.script.write_text(script)
        self.calls = self.root / "calls"
        self.env = dict(os.environ, PATH=str(self.bin), HOME=str(self.home),
                        CALLS=str(self.calls), FIXTURE=str(self.root), CATALOG=" ".join(CATALOG.split()))
        self.env.pop("XDG_CONFIG_HOME", None)

    def run_installer(self, *args, dm="tty", **env):
        result = subprocess.run(["/bin/bash", str(self.script), "--dm=" + dm, "--yes", *args],
                                env=dict(self.env, **env), capture_output=True, text=True)
        return result, self.calls.read_text() if self.calls.exists() else ""

    def portal_file(self):
        return self.home / ".config/xdg-desktop-portal/umbriel-portals.conf"

    def sibling(self, value):
        path = self.home / ".config/noctalia/90-mango-install.toml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('[shell]\nclipboard_enabled = ' + value + '\n')
        return path

    def test_fresh_signed_bootstrap_and_portals(self):
        portal = self.portal_file()
        portal.parent.mkdir(parents=True)
        portal.write_text("[preferred]\norg.freedesktop.impl.portal.Access=gtk\n")
        result, calls = self.run_installer(FRESH_TERRA="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("--repo=fedora --repo=updates", calls)
        self.assertIn("--setopt=terra-bootstrap.gpgcheck=1 --setopt=terra-bootstrap.repo_gpgcheck=1 terra-release", calls)
        self.assertNotIn("--nogpgcheck", calls)
        packages = next(line for line in calls.splitlines() if line.startswith("sudo dnf install -y umbriel "))
        for package in ("gnome-keyring", "gnome-keyring-pam", "tuned", "tuned-ppd"):
            self.assertIn(package, packages.split())
        self.assertNotIn("slurp", packages.split())
        self.assertIn("default=umbriel;gtk", portal.read_text())
        self.assertIn("org.freedesktop.impl.portal.FileChooser=luciole;gtk", portal.read_text())
        self.assertIn("org.freedesktop.impl.portal.Secret=gnome-keyring", portal.read_text())
        self.assertIn("org.freedesktop.impl.portal.Access=gtk", portal.read_text())
        self.assertIn("sudo systemctl enable tuned.service tuned-ppd.service", calls)
        self.assertIn("noctalia config validate", calls)

    def test_signature_rejection_stops(self):
        result, calls = self.run_installer(FRESH_TERRA="1", REJECT_SIGNATURE="1")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("terra-bootstrap.repo_gpgcheck=1", calls)
        self.assertNotIn("sudo dnf install -y umbriel", calls)
        self.assertNotIn("sudo systemctl enable", calls)

    def test_missing_key_stops(self):
        self.key.unlink()
        result, calls = self.run_installer(FRESH_TERRA="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing Fedora-packaged Terra signing key", result.stdout)
        self.assertNotIn("terra-bootstrap.repo_gpgcheck=1", calls)

    def test_network_and_power_guards(self):
        result, calls = self.run_installer(NETWORKD_LATE="1", POWER_MANAGER="power-profiles-daemon")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("sudo systemctl enable --now NetworkManager.service", calls)
        self.assertNotIn("sudo systemctl enable tuned.service", calls)

    def test_validator_rejection_stops(self):
        p = self.home / ".config/umbriel/config.toml"
        p.parent.mkdir(parents=True)
        p.write_text("original")
        result, calls = self.run_installer(REJECT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(p.read_text(), "original")
        self.assertNotIn("sudo systemctl enable", calls)

    def test_shared_profile_conflict_no_mutation(self):
        sibling = self.sibling("true")
        result, calls = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("shell.clipboard_enabled", result.stdout)
        self.assertEqual(sibling.read_text(), "[shell]\nclipboard_enabled = true\n")
        self.assertNotIn("sudo dnf", calls)

    def test_shared_profile_matching(self):
        sibling = self.sibling("true")
        result, calls = self.run_installer("--clipboard")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(sibling.read_text(), "[shell]\nclipboard_enabled = true\n")
        self.assertTrue(tomllib.loads((sibling.parent / "90-umbriel-install.toml").read_text())["shell"]["clipboard_enabled"])

    def test_preview_without_python_does_not_install(self):
        (self.bin / "python3").unlink()
        result, calls = self.run_installer("--check", dm="noctalia", GREETD="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("verification is pending", result.stdout)
        self.assertNotIn("sudo dnf install", calls)
        self.assertNotIn("sudo python3", calls)

    def test_switch_bootstraps_python_then_succeeds(self):
        (self.bin / "python3").unlink()
        result, calls = self.run_installer(dm="noctalia", GREETD="1", BOOTSTRAP_PYTHON="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("--repo=fedora --repo=updates --setopt=fedora.gpgcheck=1 --setopt=updates.gpgcheck=1 python3", calls)
        parsed = tomllib.loads(self.greetd.read_text())
        self.assertEqual(parsed["terminal"]["vt"], 3)
        self.assertEqual(parsed["default_session"]["user"], "greeter")
        self.assertEqual(parsed["default_session"]["command"], "/usr/bin/noctalia-greeter-session -- --session umbriel")
        self.assertTrue((self.root / "login-state/login-switch/greetd.before").is_file())
        self.assertNotIn("systemctl disable greetd.service", calls)

    def test_fresh_login_refuses_stale_switch_record(self):
        stale = self.root / "login-state/login-switch"
        stale.mkdir(parents=True)
        (stale / "unit").write_text("greetd.service\n")
        result, calls = self.run_installer(dm="noctalia")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Existing greeter switch recovery record", result.stdout)
        self.assertNotIn("sudo bash -s", calls)
        self.assertEqual(self.greetd.read_text(), self.original_greetd)
        self.assertTrue(stale.exists())

    def test_switch_rechecks_command_after_install(self):
        result, calls = self.run_installer(dm="noctalia", GREETD="1", CHANGE_GREETER="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("greetd command changed during installation", result.stdout)
        self.assertNotIn("sudo bash -s", calls)
        self.assertIn("other-greeter", self.greetd.read_text())

    def test_switch_rollback_keeps_prior_record(self):
        old_record = self.root / "login-state/login"
        old_record.mkdir(parents=True)
        (old_record / "unit").write_text("greetd.service\n")
        (old_record / "target").write_text("multi-user.target\n")
        result, calls = self.run_installer(dm="noctalia", GREETD="1", FAIL_GREETER_SETUP="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Login setup interrupted", result.stdout)
        self.assertIn("Login settings restored", result.stdout)
        self.assertEqual(self.greetd.read_text(), self.original_greetd)
        self.assertTrue(old_record.exists())
        self.assertFalse((old_record.parent / "login-switch").exists())
        self.assertNotIn("systemctl disable greetd.service", calls)

    def test_switch_detects_change_after_backup(self):
        result, calls = self.run_installer(dm="noctalia", GREETD="1", CHANGE_AFTER_BACKUP="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("greetd configuration changed after backup", result.stdout)
        self.assertIn("new-greeter", self.greetd.read_text())
        self.assertFalse((self.root / "login-state/login-switch").exists())


if __name__ == "__main__":
    unittest.main()
