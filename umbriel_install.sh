#!/usr/bin/env bash
# Fedora 45 Minimal • Umbriel + Noctalia desktop. Run as the intended desktop user.
set -Eeuo pipefail
umask 077
die() { echo "Error: $*" >&2; exit 1; }
ask() { local reply; read -r -p "$1 [y/N] " reply && [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]; }
usage() {
cat <<'HELP'
bash umbriel_install.sh [--dm=noctalia|tuigreet|ly|sddm|tty] [--tty] [--clipboard] [--extras] [--check]
  --dm=NAME    Select login manager (interactive default: Noctalia Greeter)
              --dm=noctalia also switches an existing greetd+tuigreet setup
  --tty        Alias for --dm=tty; leave boot target unchanged
  --clipboard  Enable Noctalia clipboard history (may include secrets)
  --extras     Include Flatpak and optional media, diagnostics and utility apps
  --check      Preview packages and repository setup; no repository changes
  --restore    Undo the most recent configuration deployment, keeping edits
  --yes        Accept installation confirmation (not recovery)
  --restore-login  Restore the previous login manager configuration from a TTY
  --help       Show this message
Requires a local Fedora 45 RPM installation, internet and sudo.
Installation enables Terra and RPM Fusion Free/Nonfree.
Terra bootstrap verifies packages and repository metadata with the Fedora-packaged signing key.
--restore leaves RPMs, repositories, services, user directories and boot settings in place.
--restore-login reverses login service, greetd configuration and boot target changes.
HELP
}
dm=auto history_enabled=0 extras=0 check=0 restore=0 restore_login=0 yes=0
for arg; do
 case "$arg" in
 --tty) dm="tty";; --dm=noctalia|--dm=sddm|--dm=ly|--dm=tuigreet|--dm=tty) dm=${arg#*=};; --clipboard) history_enabled=1;; --extras) extras=1;;
 --yes) yes=1;; --restore-login) restore_login=1;; --check) check=1;; --restore) restore=1;; --help|-h) usage; exit;;
 *) die "Unknown option $arg";;
 esac
done
(( EUID != 0 )) || die "Run as your desktop user without sudo. The script invokes sudo as needed."
cfg=$HOME/.config
state=$HOME/.local/state/umbriel-install
files=(umbriel/installer-base.toml umbriel/config.toml umbriel/keys.txt noctalia/90-umbriel-install.toml ghostty/config.ghostty umbriel-mimeapps.list xdg-desktop-portal/umbriel-portals.conf)
exists() { [[ -e $1 || -L $1 ]]; }
noctalia_defaults() {
 local history_bool=false
 (( ! history_enabled )) || history_bool=true
cat <<CONF
[shell]
polkit_agent = true
clipboard_enabled = $history_bool

[theme]
mode = "dark"

[bar.default]
position = "top"

[lockscreen]
enabled = true
lock_before_suspend = true

[idle.behavior.lock]
enabled = true
action = "lock"
timeout = 300

[shell.screenshot]
directory = "~/Pictures/Screenshots"
save_to_file = true
copy_to_clipboard = false
CONF
}
check_shared_noctalia() {
 local sibling="$cfg/noctalia/90-mango-install.toml"
 exists "$sibling" || return 0
 [[ -f $sibling && ! -L $sibling ]] || die "Refusing nonregular Noctalia fragment: $sibling"
 command -v python3 >/dev/null || die "Python 3 is required to check the shared Noctalia profile; install python3 and retry"
 noctalia_defaults | python3 -c '
import sys, tomllib
expected = tomllib.loads(sys.stdin.read())
with open(sys.argv[1], "rb") as stream:
    sibling = tomllib.load(stream)
def conflicts(wanted, actual, prefix=""):
    for key, value in wanted.items():
        if key not in actual:
            continue
        path = prefix + key
        current = actual[key]
        if isinstance(value, dict) and isinstance(current, dict):
            yield from conflicts(value, current, path + ".")
        elif type(current) is not type(value) or current != value:
            yield path
diff = list(conflicts(expected, sibling))
if diff:
    sys.exit("Conflicting shared Noctalia defaults: " + ", ".join(diff) +
             ". Match --clipboard choices and reconcile " + sys.argv[1] +
             " before retrying; existing configuration has not been rewritten.")
' "$sibling" || die 'Shared Noctalia defaults conflict or could not be checked'
}
restore_files() {
 local f
 for f in "${files[@]}"; do
   [[ -f $backup/changed/$f ]] || continue
   mkdir -p "$backup/after/$(dirname -- "$f")" "$cfg/$(dirname -- "$f")"
   if exists "$cfg/$f"; then
     [[ ! -d $cfg/$f ]] || die "Directory at $cfg/$f"
     mv -T "$cfg/$f" "$backup/after/$f"
   fi
   if exists "$backup/before/$f"; then cp -a "$backup/before/$f" "$cfg/$f"; fi
   rm "$backup/changed/$f"
 done
 echo "Previous configuration restored. Displaced files are in $backup/after"
 if exists "$cfg/noctalia/90-mango-install.toml"; then
  echo "Review the shared Noctalia settings after restoring; the other installer has its own defaults."
 fi
}
# System recovery state is root-owned and separate from desktop backups.
login_state=/var/lib/umbriel-install/login
login_switch_state=/var/lib/umbriel-install/login-switch
switch_greeter=0
restore_login_state() {
 sudo bash -s -- "$login_state" "$login_switch_state" "${1:-}" <<'RECOVER'
set -eu
p=$1
# Automatic rollback names its exact transaction; manual restore prefers a
# greeter-only switch, which can follow a successful initial installation.
if [[ -n $3 ]]; then
 [[ $3 == "$1" || $3 == "$2" ]] || exit 1
 p=$3
elif [[ $p != "$2" && -d $2 ]]; then p=$2; fi
[[ -d $p && ! -L $p ]] || { echo 'No login recovery record' >&2; exit 1; }
read -r unit < "$p/unit"
read -r target < "$p/target"
case "$unit" in greetd.service|sddm.service|ly@tty2.service|ly.service) ;; *) exit 1;; esac
[[ $target =~ ^[a-zA-Z0-9_.-]+\.target$ ]] || exit 1
if [[ ! -f $p/keep-service ]]; then systemctl disable "$unit"; fi
if [[ -f $p/greetd.before && ( -z $3 || -f $p/greetd-written ) ]]; then
 cp -a -- "$p/greetd.before" /etc/greetd/config.toml
 restorecon /etc/greetd/config.toml
fi
if [[ -f $p/getty-enabled ]]; then systemctl enable getty@tty2.service; fi
if [[ ! -f $p/keep-service ]]; then systemctl set-default "$target"; fi
rm -rf -- "$p"
echo 'Login settings restored for next boot; running sessions were not stopped.'
RECOVER
}
if (( restore_login )); then
 (( $# == 1 )) || die 'Use --restore-login alone'
 ask 'Restore previous login settings for next boot?' || exit 1
 restore_login_state
 exit
fi

if (( restore )); then
 (( $# == 1 )) || die "Use --restore alone"
 [[ -f $state/latest ]] || die "No configuration backup"
 read -r name < "$state/latest"
 [[ $name =~ ^run\.[a-zA-Z0-9]+$ ]] || die "Invalid backup ID"
 backup=$state/$name
 [[ -d $backup/changed ]] || die "Backup missing"
 ask "Restore configuration from $backup?" || exit 1
 restore_files
 rm "$state/latest"
 exit
fi
[[ ${XDG_CONFIG_HOME:-$cfg} == "$cfg" ]] || die "This installer uses ~/.config"
# shellcheck disable=SC1091
source /etc/os-release
[[ $ID == fedora && ${VERSION_ID:-} == 45 && ! -e /run/ostree-booted && -d /run/systemd/system ]] || die "Use a booted, non-Atomic Fedora 45 system"
mkdir -p "$state"
log=$(mktemp "$state/install.XXXXXXXX.log")
exec > >(tee -a "$log") 2>&1
echo "Log: $log"
echo "Detected $PRETTY_NAME"
command -v sudo >/dev/null || die "Install sudo and authorize this user first"
check_shared_noctalia
# Preserve any existing enabled or running display manager, including Ly instances.
existing_dm() {
 local unit status listing active ignore=${1:-}
 listing=$(systemctl list-unit-files --type=service --no-legend --no-pager) || die "Cannot inspect systemd units"
 active=$(systemctl list-units --type=service --state=active,activating --no-legend --no-pager --plain) || die "Cannot inspect active services"
 if exists /etc/systemd/system/display-manager.service; then
  [[ -n $ignore && $(basename "$(readlink -f /etc/systemd/system/display-manager.service)") == "$ignore" ]] || return 0
 fi
 while read -r unit status _; do
  [[ $unit != "$ignore" ]] || continue
  case "$unit" in sddm.service|gdm.service|lightdm.service|greetd.service|lxdm.service|xdm.service|ly.service|ly@*.service)
   if [[ $status == enabled* || $status == linked* ]] || systemctl is-active --quiet "$unit"; then return 0; fi;;
  esac
 done <<< "$listing"
 while read -r unit _; do
  [[ $unit != "$ignore" ]] || continue
  case "$unit" in sddm.service|gdm.service|lightdm.service|greetd.service|lxdm.service|xdm.service|ly.service|ly@*.service) return 0;; esac
 done <<< "$active"
 return 1
}
read_greeter_command() {
 sudo python3 -c 'import pathlib, sys, tomllib; p=pathlib.Path("/etc/greetd/config.toml"); (p.is_file() and not p.is_symlink()) or sys.exit("Refusing nonregular greetd configuration"); print(tomllib.load(p.open("rb"))["default_session"]["command"])'
}
if existing_dm; then
 if [[ $dm == noctalia ]] && systemctl is-enabled --quiet greetd.service && ! existing_dm greetd.service; then
  # Only switch an explicitly selected existing greetd+tuigreet installation.
  if ! command -v python3 >/dev/null; then
   if (( check )); then
    echo 'Python 3 is missing; previewing packages only. Existing greetd command verification is pending.'
   else
    (( yes )) || ask 'Install Python 3 from Fedora to inspect the existing greetd configuration?' || exit 1
    sudo dnf install -y --repo=fedora --repo=updates --setopt=fedora.gpgcheck=1 --setopt=updates.gpgcheck=1 python3
    command -v python3 >/dev/null || die 'Python 3 installation failed'
   fi
  fi
  if command -v python3 >/dev/null; then
   old_command=$(read_greeter_command)
   if [[ $old_command =~ ^(/usr/bin/)?tuigreet([[:space:]]|$) ]]; then
    switch_greeter=1
    login_state=$login_switch_state
    echo 'Will switch existing greetd from Tuigreet to Noctalia Greeter for next boot.'
   elif [[ $old_command =~ ^/usr/bin/noctalia-greeter-session([[:space:]]|$) ]]; then
    echo 'Noctalia Greeter is already configured; keeping it.'
    dm=keep
   else
    die 'Existing greetd does not use Tuigreet; refusing to overwrite its settings.'
   fi
  fi
 else
  echo "Keeping the existing display manager and boot target. To switch existing greetd+Tuigreet, use --dm=noctalia."
  dm=keep
 fi
elif [[ $dm == auto ]]; then
 if [[ -t 0 && $yes == 0 ]]; then
  echo 'Select login manager: 1) greetd + Noctalia Greeter (default)  2) Ly  3) SDDM  4) manual TTY  5) greetd + Tuigreet'
  while true; do
   read -r -p 'Choice [1]: ' choice || die 'No selection; use --dm=NAME'
   case "$choice" in ''|1) dm=noctalia; break;; 2) dm=ly; break;; 3) dm=sddm; break;; 4) dm="tty"; break;; 5) dm=tuigreet; break;; *) echo 'Choose 1-5';; esac
  done
 else dm=noctalia; fi
fi
echo "Login manager choice: $dm"
# Respect pre-existing network and power-management choices.
networkd_in_use() {
 systemctl is-active --quiet systemd-networkd.service ||
   systemctl is-enabled --quiet systemd-networkd.service
}
other_power_manager() {
 rpm -q power-profiles-daemon >/dev/null 2>&1 ||
   rpm -q tlp >/dev/null 2>&1 ||
   rpm -q tlp-pd >/dev/null 2>&1 ||
   systemctl is-active --quiet power-profiles-daemon.service ||
   systemctl is-active --quiet tlp.service ||
   systemctl is-active --quiet tlp-pd.service
}
setup_tuned=0
if ! other_power_manager; then setup_tuned=1; fi
core=(umbriel luciole ghostty noctalia firefox google-noto-sans-cjk-fonts
 xdg-desktop-portal xdg-desktop-portal-umbriel xdg-desktop-portal-gtk
 gnome-keyring gnome-keyring-pam
 pipewire pipewire-libs pipewire-pulseaudio pipewire-alsa wireplumber
 NetworkManager NetworkManager-wifi bluez polkit gvfs udisks2 xdg-user-dirs xdg-utils
 xorg-x11-server-Xwayland mesa-dri-drivers python3)
optional=(dbus-tools
 mesa-vulkan-drivers alsa-utils pipewire-utils upower
 gvfs-mtp gvfs-gphoto2 gvfs-smb gvfs-nfs
 papirus-icon-theme adw-gtk3-theme
 google-noto-sans-fonts google-noto-color-emoji-fonts jetbrains-mono-fonts
 dejavu-sans-mono-fonts nano git unzip zip bash-completion libnotify)
if (( setup_tuned )); then core+=(tuned tuned-ppd); fi
case "$dm" in
 sddm) core+=(sddm); optional+=(sddm-wayland-generic sddm-themes);;
 ly) core+=(ly ly-selinux);;
 noctalia) core+=(greetd greetd-selinux noctalia-greeter);;
 tuigreet) core+=(greetd tuigreet greetd-selinux);;
esac
if [[ $dm =~ ^(sddm|ly|tuigreet|noctalia)$ ]]; then core+=(policycoreutils); fi
if (( extras )); then optional+=(flatpak fastfetch mousepad mpv imv btop); fi
sudo -v
dnf_args=()
(( ! yes )) || dnf_args+=(-y)
# Use official RPM Fusion release RPMs. Do not disable GPG checks.
fusion_urls=()
for kind in free nonfree; do
 if ! rpm -q "rpmfusion-$kind-release" >/dev/null 2>&1; then
  fusion_urls+=("https://mirrors.rpmfusion.org/$kind/fedora/rpmfusion-$kind-release-45.noarch.rpm")
 fi
done
if (( check )); then
 echo "Terra and RPM Fusion Free/Nonfree will be enabled at install time; --check does not alter repository settings."
else
 echo 'Repository setup: Terra and RPM Fusion Free/Nonfree.'
 (( yes )) || ask 'Proceed with repository setup?' || exit 1
 if ! rpm -q terra-release >/dev/null 2>&1; then
  echo "Bootstrapping Terra with the Fedora-packaged Terra 45 signing key."
  sudo dnf install "${dnf_args[@]}" --repo=fedora --repo=updates \
   --setopt=fedora.gpgcheck=1 --setopt=updates.gpgcheck=1 distribution-gpg-keys
  terra_key=/usr/share/distribution-gpg-keys/terra/RPM-GPG-KEY-terra45
  [[ -s $terra_key && $(rpm -qf --qf '%{NAME}' "$terra_key") == distribution-gpg-keys ]] ||
   die "Missing Fedora-packaged Terra signing key: $terra_key"
  rpm -V distribution-gpg-keys || die 'The installed signing-key package failed verification'
  sudo dnf install "${dnf_args[@]}" --repofrompath 'terra-bootstrap,https://repos.fyralabs.com/terra45' \
   --repo=terra-bootstrap --setopt=terra-bootstrap.gpgkey="file://$terra_key" \
   --setopt=terra-bootstrap.gpgcheck=1 --setopt=terra-bootstrap.repo_gpgcheck=1 terra-release
 fi
 # Keep Terra base enabled; do not add the optional Terra Mesa/NVIDIA/Extras repos.
 sudo dnf --setopt=terra.gpgcheck=1 --setopt=terra.repo_gpgcheck=1 install "${dnf_args[@]}" dnf5-plugins
 sudo dnf config-manager setopt terra.enabled=1 terra.gpgcheck=1 terra.repo_gpgcheck=1
 if (( ${#fusion_urls[@]} )); then sudo dnf install "${dnf_args[@]}" "${fusion_urls[@]}"; fi
 sudo dnf config-manager setopt rpmfusion-free.enabled=1 rpmfusion-free-updates.enabled=1 rpmfusion-nonfree.enabled=1 rpmfusion-nonfree-updates.enabled=1
fi
sudo dnf --refresh makecache
# Resolve exact RPM names before installing.
catalog=$({ sudo dnf -q repoquery --available --queryformat $'%{name}\n' && rpm -qa --qf $'%{NAME}\n'; } | sort -u)
[[ -n $catalog ]] || die "Empty DNF catalog"
declare -A available=()
while read -r p; do
 [[ $p =~ ^[a-zA-Z0-9+_.-]+$ ]] || continue
 available[${p,,}]=$p
done <<< "$catalog"
packages=() missing=() skipped=() pending=()
for p in "${core[@]}"; do
 if [[ -n ${available[${p,,}]:-} ]]; then packages+=("${available[${p,,}]}");
 elif (( check )) && ! rpm -q terra-release >/dev/null 2>&1 && [[ $p =~ ^(umbriel|luciole|ghostty|xdg-desktop-portal-umbriel|noctalia-greeter)$ ]]; then pending+=("$p");
 else missing+=("$p"); fi
done
for p in "${optional[@]}"; do
 if [[ -n ${available[${p,,}]:-} ]]; then packages+=("${available[${p,,}]}"); else skipped+=("$p"); fi
done
echo "Packages: ${packages[*]}"
echo "Pending Terra package checks: ${pending[*]:-none}"
echo "Unavailable optional packages (non-fatal): ${skipped[*]:-none}"
(( ! ${#missing[@]} )) || die "Missing required packages: ${missing[*]}. Check Fedora and updates repositories (target Fedora 45)."
if [[ $dm =~ ^(sddm|ly|tuigreet|noctalia)$ ]]; then echo "$dm will be enabled for the next boot after validation."; fi
if networkd_in_use; then
 echo "Keeping systemd-networkd; NetworkManager will not be explicitly enabled or started."
else
 echo "NetworkManager will be enabled and started unless systemd-networkd is configured during installation."
fi
if (( setup_tuned )); then
 echo "TuneD and tuned-ppd will be installed for power-profile support."
else
 echo "Keeping the existing power manager."
fi
echo "Bluetooth will be enabled. Noctalia is configured to lock after 5 minutes."
(( ! history_enabled )) || echo "Noctalia clipboard history enabled. Clear unpinned history with noctalia msg clipboard-clear."
(( ! check )) || exit 0
for f in "${files[@]}"; do
 parent="$cfg/$(dirname -- "$f")"
 [[ ! -L $cfg && ! -L $parent ]] || die "Refusing symlinked configuration directory: $parent"
 if exists "$cfg/$f"; then
  [[ -f $cfg/$f && ! -L $cfg/$f ]] || die "Refusing nonregular file or link $cfg/$f"
  echo "Will back up and replace $cfg/$f"
 fi
done
(( yes )) || ask "Install packages and deploy the listed desktop settings?" || exit 1
sudo dnf install "${dnf_args[@]}" "${packages[@]}"
for cmd in umbriel start-umbriel noctalia ghostty luciole wpctl; do
 command -v "$cmd" >/dev/null || die "Missing executable $cmd"
done
[[ -f /usr/share/wayland-sessions/umbriel.desktop ]] || die "Missing packaged Umbriel session"
[[ -r /usr/share/umbriel/config.toml ]] || die "Missing packaged Umbriel config"
mkdir -p "$state"
backup=$(mktemp -d "$state/run.XXXXXXXX")
stage=$backup/new
mkdir -p "$backup/changed"
for f in "${files[@]}"; do mkdir -p "$stage/$(dirname -- "$f")"; done
echo "Staging in $backup"
# Copy the packaged starting config and remove its Super+Return binding.
# Some Umbriel versions reject the newer unbind action, so omit the key
# at the source instead. Never modify the RPM-owned configuration.
python3 - /usr/share/umbriel/config.toml "$stage/umbriel/installer-base.toml" <<'PYTHON'
import pathlib
import re
import sys
import tomllib

source, target = map(pathlib.Path, sys.argv[1:])
text = source.read_text(encoding="utf-8")
expected = tomllib.loads(text)
binds = expected.get("keybinds", {})
if "Mod+Return" in binds:
    del binds["Mod+Return"]
    lines = text.splitlines(keepends=True)
    for i, line in enumerate(lines):
        if not re.match(r"""^\s*["']Mod\+Return["']\s*=""", line):
            continue
        # Support a normal one-line binding and multiline TOML values.
        for end in range(i + 1, min(len(lines), i + 32) + 1):
            candidate = "".join(lines[:i] + lines[end:])
            try:
                parsed = tomllib.loads(candidate)
            except tomllib.TOMLDecodeError:
                continue
            if parsed == expected:
                text = candidate
                break
        else:
            continue
        break
    else:
        sys.exit("Cannot safely remove the packaged Mod+Return binding")
target.write_text(text, encoding="utf-8")
PYTHON
# Older Umbriel releases used spawn: rather than spawn followed by a space.
spawn_prefix='spawn '
if grep -Eq '^[[:space:]]*"[^#"]+"[[:space:]]*=.*"spawn:' /usr/share/umbriel/config.toml; then spawn_prefix='spawn:'; fi
cat > "$stage/umbriel/config.toml" <<CONF
[include]
files = ["installer-base.toml"]

[general]
autostart = ["noctalia"]

[environment]
TERMINAL = "ghostty"

[appearance]
prefer_no_csd = true
border_width = 2
corner_radius = 10

[keybinds]
"Mod+T" = "${spawn_prefix}ghostty"
"Mod+D" = "${spawn_prefix}noctalia msg panel-toggle launcher"
"Mod+E" = "${spawn_prefix}luciole"
"Mod+B" = "${spawn_prefix}firefox"
"Mod+Q" = "window-close"
"Mod+F" = "window-toggle-fullscreen"
"Mod+Space" = "window-toggle-floating"
"Mod+O" = "overview-toggle"
"Mod+L" = "${spawn_prefix}noctalia msg session lock"
"Mod+N" = "${spawn_prefix}noctalia msg panel-toggle control-center notifications"
"Mod+S" = "${spawn_prefix}noctalia msg panel-toggle control-center"
"Mod+Comma" = "${spawn_prefix}noctalia msg settings-toggle"
"Mod+W" = "${spawn_prefix}noctalia msg panel-toggle wallpaper"
"Print" = "${spawn_prefix}noctalia msg screenshot-region"
"Mod+Print" = "${spawn_prefix}noctalia msg screenshot-fullscreen all"
"XF86AudioRaiseVolume" = "${spawn_prefix}noctalia msg volume-up"
"XF86AudioLowerVolume" = "${spawn_prefix}noctalia msg volume-down"
"XF86AudioMute" = "${spawn_prefix}noctalia msg volume-mute"
"XF86AudioMicMute" = "${spawn_prefix}noctalia msg mic-mute"
"XF86MonBrightnessUp" = "${spawn_prefix}noctalia msg brightness-up"
"XF86MonBrightnessDown" = "${spawn_prefix}noctalia msg brightness-down"
"XF86AudioPlay" = "${spawn_prefix}noctalia msg media toggle"
"XF86AudioNext" = "${spawn_prefix}noctalia msg media next"
"XF86AudioPrev" = "${spawn_prefix}noctalia msg media previous"
CONF
cat > "$stage/umbriel/keys.txt" <<'KEYS'
Umbriel | Mod is Super in a native Wayland session
Super + T / D / E / B         Ghostty / launcher / Luciole / Firefox
Super + Q / F / Space         Close / fullscreen / float
Super + O                     Overview
Super + N / L                 Notifications / lock
Super + S / comma / W         Control center / settings / wallpaper
Super + Escape                Quit (confirmation)
Print / Super + Print         Save region / all monitors
Other window and workspace controls retain the packaged Umbriel defaults.
Configuration changes normally reload automatically.
KEYS
if (( history_enabled )); then
 printf '"Mod+V" = "%snoctalia msg panel-toggle clipboard"\n' "$spawn_prefix" >> "$stage/umbriel/config.toml"
 echo 'Super + V                     Noctalia clipboard history' >> "$stage/umbriel/keys.txt"
fi
noctalia_defaults > "$stage/noctalia/90-umbriel-install.toml"
cat > "$stage/ghostty/config.ghostty" <<'TERM'
font-size = 12
window-padding-x = 10
window-padding-y = 10
background = #1e1e2e
foreground = #cdd6f4
cursor-color = #f5e0dc
selection-background = #585b70
TERM
# Use a desktop-specific MIME association, so other desktop sessions are untouched.
# Identify Luciole's actual desktop ID from installed package files.
luciole_desktop=$(rpm -ql luciole | while IFS= read -r p; do
 if [[ $p == /usr/share/applications/*.desktop && -f $p ]] && grep -Eq '^MimeType=.*inode/directory(;|$)' "$p"; then basename "$p"; fi
done)
[[ $luciole_desktop =~ ^[a-zA-Z0-9_.-]+\.desktop$ ]] || die "Cannot identify an unambiguous Luciole file-manager desktop entry"
python3 - "$cfg/umbriel-mimeapps.list" "$stage/umbriel-mimeapps.list" "$luciole_desktop" <<'PYTHON'
import configparser, pathlib, sys
src, dst, desktop = sys.argv[1:]
conf = configparser.ConfigParser(interpolation=None, strict=False)
conf.optionxform = str
if pathlib.Path(src).is_file():
    conf.read(src, encoding="utf-8")
if not conf.has_section("Default Applications"):
    conf.add_section("Default Applications")
conf["Default Applications"]["inode/directory"] = desktop + ";"
with open(dst, "w", encoding="utf-8") as fp:
    conf.write(fp, space_around_delimiters=False)
PYTHON
# Base the desktop-specific override on Umbriel's packaged routing so native
# screen capture and Luciole/GTK file picking remain available.
python3 - /usr/share/xdg-desktop-portal/umbriel-portals.conf \
 "$cfg/xdg-desktop-portal/umbriel-portals.conf" "$stage/xdg-desktop-portal/umbriel-portals.conf" <<'PYTHON'
import configparser, pathlib, sys
packaged, existing, target = map(pathlib.Path, sys.argv[1:])
def parse(path):
    conf = configparser.ConfigParser(interpolation=None)
    conf.optionxform = str
    with path.open(encoding="utf-8") as stream:
        conf.read_file(stream)
    return conf
conf = parse(packaged)
preferred = conf["preferred"]
default = preferred.get("default", "")
if default.split(";")[0] != "umbriel" or "gtk" not in default.split(";"):
    sys.exit("Unexpected packaged Umbriel portal defaults")
chooser = "org.freedesktop.impl.portal.FileChooser"
preferred.setdefault(chooser, "luciole;gtk")
if preferred[chooser].split(";")[0] != "luciole" or "gtk" not in preferred[chooser].split(";"):
    sys.exit("Unexpected packaged file-chooser routing")
secret = "org.freedesktop.impl.portal.Secret"
preferred[secret] = "gnome-keyring"
if existing.is_file():
    custom = parse(existing)
    for section in custom.sections():
        if not conf.has_section(section):
            conf.add_section(section)
        for key, value in custom.items(section):
            if section == "preferred":
                if key in ("default", chooser, secret) and value != preferred[key]:
                    sys.exit(f"Conflicting existing Umbriel portal preference: {key}; reconcile {existing} before retrying")
                if key in ("org.freedesktop.impl.portal.ScreenCast", "org.freedesktop.impl.portal.Screenshot") and value.split(";")[0] != "umbriel":
                    sys.exit(f"Conflicting existing native capture preference: {key}; reconcile {existing} before retrying")
            conf[section][key] = value
with target.open("w", encoding="utf-8") as stream:
    conf.write(stream, space_around_delimiters=False)
PYTHON
noctalia config validate "$stage/noctalia/90-umbriel-install.toml" ||
 die "Noctalia rejected the staged configuration; desktop files are unchanged."
umbriel config validate -c "$stage/umbriel/config.toml" || die "Umbriel rejected the staged config"
ghostty +validate-config --config-file="$stage/ghostty/config.ghostty" || die "Ghostty rejected the staged config"
check_shared_noctalia
for f in "${files[@]}"; do
 mkdir -p "$cfg/$(dirname -- "$f")" "$backup/before/$(dirname -- "$f")" "$backup/changed/$(dirname -- "$f")"
 if exists "$cfg/$f"; then
  if cmp -s "$cfg/$f" "$stage/$f"; then continue; fi
  cp -a "$cfg/$f" "$backup/before/$f"
 fi
 touch "$backup/changed/$f"
done
if [[ -n $(find "$backup/changed" -type f -print -quit) ]]; then
 echo "${backup##*/}" > "$backup/latest"
 mv -T "$backup/latest" "$state/latest"
 echo "Use --restore to undo this configuration deployment."
 for f in "${files[@]}"; do
  [[ -f $backup/changed/$f ]] || continue
  install -m 600 "$stage/$f" "$cfg/$f"
 done
fi
xdg-user-dirs-update
if command -v gsettings >/dev/null; then
 gsettings set org.gnome.desktop.interface color-scheme prefer-dark || true
fi
if (( extras )) && command -v flatpak >/dev/null; then
 flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || echo "Flathub setup failed" >&2
fi
mkdir -p "$HOME/Pictures/"{Wallpapers,Screenshots}
# Recheck after the package transaction, in case the system configuration changed.
if networkd_in_use; then
 echo "Keeping systemd-networkd. Noctalia network controls may require manual migration."
else
 sudo systemctl enable --now NetworkManager.service
fi
if (( setup_tuned )); then
 if other_power_manager; then
  echo "Keeping the existing power manager; not enabling TuneD."
 else
  sudo systemctl enable tuned.service tuned-ppd.service || echo "Check TuneD services after reboot" >&2
 fi
fi
sudo systemctl enable --now bluetooth.service || echo "Check Bluetooth hardware and bluetooth.service" >&2
# Configure only the selected manager, never stop a running login session.
if [[ $dm =~ ^(sddm|ly|tuigreet|noctalia)$ ]]; then
 systemctl get-default > "$backup/previous-target"
 case "$dm" in
  sddm) unit=sddm.service;;
  ly)
   if systemctl cat ly@tty2.service >/dev/null 2>&1; then unit=ly@tty2.service
   elif systemctl cat ly.service >/dev/null 2>&1; then unit=ly.service
   else die 'No supported Ly service found'; fi;;
  tuigreet|noctalia) unit=greetd.service;;
 esac
 systemctl cat "$unit" >/dev/null || die "Missing service $unit"
 if (( switch_greeter )); then
  systemctl is-enabled --quiet greetd.service || die 'greetd was disabled during installation'
  if existing_dm greetd.service; then die 'Another display manager is configured; leaving it untouched'; fi
  [[ $(read_greeter_command) == "$old_command" ]] || die 'greetd command changed during installation; leaving it untouched'
 else
  if existing_dm; then die 'A display manager was enabled during installation; leaving it untouched'; fi
  if sudo test -e "$login_switch_state"; then die 'Existing greeter switch recovery record; use --restore-login first'; fi
 fi
 # Save the previous state before any privileged login changes.
 sudo bash -s -- "$login_state" "$unit" "$switch_greeter" "${old_command:-}" <<'SAVE'
set -eu
p=$1; unit=$2; switch_greeter=$3
install -d -m 0700 /var/lib/umbriel-install
mkdir -m 0700 "$p" || { echo 'Existing recovery record; use --restore-login first' >&2; exit 1; }
trap 'rm -rf -- "$p"' ERR
printf '%s\n' "$unit" > "$p/unit"
systemctl get-default > "$p/target"
if [[ $switch_greeter == 1 ]]; then touch "$p/keep-service"; fi
if [[ $unit == greetd.service ]]; then
 if [[ ! -f /etc/greetd/config.toml || -L /etc/greetd/config.toml ]]; then
  echo 'Refusing nonregular greetd configuration' >&2
  false
 fi
 cp -a /etc/greetd/config.toml "$p/greetd.before"
 if [[ $switch_greeter == 1 ]]; then
  python3 -c 'import sys,tomllib; command=tomllib.load(open(sys.argv[1],"rb"))["default_session"]["command"]; sys.exit(0 if command == sys.argv[2] else "greetd command changed before backup")' "$p/greetd.before" "$4"
 fi
fi
if [[ $unit == ly@tty2.service ]]; then
 status=$(systemctl is-enabled getty@tty2.service 2>/dev/null || true)
 case "$status" in enabled) touch "$p/getty-enabled";; disabled|static|indirect|generated|masked) ;; *) echo "Unexpected getty state: $status" >&2; exit 1;; esac
fi
trap - ERR
SAVE
 login_pending=1
 login_exit() {
  local rc=$?
  trap - EXIT
  if (( login_pending )); then
   echo 'Login setup interrupted; attempting rollback.' >&2
   restore_login_state "$login_state" || echo 'Rollback incomplete: run --restore-login from a TTY.' >&2
  fi
  exit "$rc"
 }
 trap login_exit EXIT
 trap 'exit 130' INT
 trap 'exit 143' TERM
 if [[ $dm == tuigreet || $dm == noctalia ]]; then
  if [[ $dm == tuigreet ]]; then
   command -v tuigreet >/dev/null || die 'Missing tuigreet executable'
   greeter_command='/usr/bin/tuigreet --time --cmd start-umbriel'
  else
   [[ -x /usr/bin/noctalia-greeter-session ]] || die 'Missing Noctalia Greeter session wrapper'
   [[ -x /usr/bin/noctalia-greeter-apply-appearance ]] || die 'Missing Noctalia Greeter state setup helper'
   greeter_command='/usr/bin/noctalia-greeter-session -- --session umbriel'
  fi
  greeter=$(sudo python3 -c 'import tomllib; print(tomllib.load(open("/etc/greetd/config.toml","rb"))["default_session"]["user"])')
  if [[ ! $greeter =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ || $greeter == root ]] || ! id "$greeter" >/dev/null; then
   die 'Cannot identify packaged greetd greeter account'
  fi
  [[ $(id -u "$greeter") != 0 ]] || die 'Greeter must not be root'
  # Preserve all existing greetd settings, including VT and greeter account.
  sudo python3 - "$greeter_command" "$login_state" <<'GREETER_CONFIG'
import json, os, pathlib, re, sys, tempfile, tomllib
p = pathlib.Path("/etc/greetd/config.toml")
if p.is_symlink() or not p.is_file():
    sys.exit("Refusing nonregular greetd configuration")
recovery = pathlib.Path(sys.argv[2])
original = (recovery / "greetd.before").read_bytes()
if p.read_bytes() != original:
    sys.exit("greetd configuration changed after backup; refusing to overwrite")
old = original.decode("utf-8")
expected = tomllib.loads(old)
expected["default_session"]["command"] = sys.argv[1]
lines = old.splitlines(keepends=True)
section = ""
for i, line in enumerate(lines):
    header = re.match(r"^\s*\[([^\]]+)\]", line)
    if header:
        section = header.group(1).strip()
    if section == "default_session" and re.match(r"^\s*command\s*=", line):
        lines[i] = "command = " + json.dumps(sys.argv[1]) + "\n"
        break
else:
    sys.exit("No editable default_session command")
new = "".join(lines)
if tomllib.loads(new) != expected:
    sys.exit("Refusing unexpected greetd configuration changes")
st = p.stat()
fd, name = tempfile.mkstemp(prefix=".umbriel-greetd-", dir=p.parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(new)
        os.fchown(f.fileno(), st.st_uid, st.st_gid)
        os.fchmod(f.fileno(), st.st_mode & 0o777)
    if p.read_bytes() != original:
        sys.exit("greetd configuration changed during preparation; refusing to overwrite")
    (recovery / "greetd-written").touch()
    os.replace(name, p)
finally:
    if os.path.exists(name):
        os.unlink(name)
GREETER_CONFIG
  if [[ $dm == noctalia ]]; then
   # Upstream's state-only setup preserves Fedora's PAM configuration.
   sudo env GREETER_USER="$greeter" /usr/bin/noctalia-greeter-apply-appearance --setup-system
   [[ $(sudo stat -c %U /var/lib/noctalia-greeter) == "$greeter" ]] || die 'Noctalia Greeter state owner mismatch'
   [[ $(sudo stat -c %a /var/lib/noctalia-greeter) == 750 ]] || die 'Noctalia Greeter state directory must have mode 0750'
   sudo restorecon -RF /var/lib/noctalia-greeter
  fi
  sudo restorecon -v /etc/greetd/config.toml
 fi
 if [[ $unit == ly@tty2.service ]] && sudo test -f "$login_state/getty-enabled"; then
  sudo systemctl disable getty@tty2.service
 fi
 if (( ! switch_greeter )); then
  sudo systemctl enable "$unit"
  sudo systemctl set-default graphical.target
 fi
 login_pending=0
 trap - EXIT INT TERM
 echo "Reboot when ready. Selected login manager: $dm ($unit)."
 echo 'To reverse login changes from a TTY: ./umbriel_install.sh --restore-login'
 echo 'SELinux remains enabled. Inspect journalctl -b and sudo ausearch -m AVC -ts boot if login fails.'

else
 echo "Select Umbriel at login or run start-umbriel from a local text console."
fi
cat "$cfg/umbriel/keys.txt"
echo "Backup directory: $backup"
echo "Test Super+L, password unlock and suspend/resume before relying on automatic locking."
echo "Existing Noctalia GUI settings or other TOML fragments may override installer defaults; check Security and Clipboard in Settings."
echo "Existing desktop packages are not uninstalled automatically; log out before starting the new session."

