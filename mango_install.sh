#!/usr/bin/env bash
# Fedora 45 Minimal • MangoWM + Noctalia desktop. Run as the intended desktop user.
set -Eeuo pipefail
umask 077
die() { echo "Error: $*" >&2; exit 1; }
ask() { local reply; read -r -p "$1 [y/N] " reply && [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]; }
usage() {
cat <<'HELP'
bash mango_install.sh [--dm=sddm|ly|tuigreet|tty] [--tty] [--clipboard] [--extras] [--check]
  --dm=NAME    Select login manager without a menu (default: interactive)
  --tty        Alias for --dm=tty; leave boot target unchanged
  --clipboard  Enable Noctalia clipboard history (may include secrets)
  --extras     Include Flatpak and optional media, diagnostics and utility apps
  --check      Preview packages and repository setup; no repository changes
  --restore    Undo the most recent configuration deployment, keeping edits
  --yes        Accept installation confirmation (not recovery)
  --restore-login  Restore the previous login manager configuration from a TTY
  --help       Show this message
Requires a local Fedora 45 RPM installation, internet and sudo.
Installation enables RPM Fusion Free and Nonfree.
--restore leaves RPMs, repositories, services, user directories and boot settings in place.
--restore-login reverses login service, greetd configuration and boot target changes.
HELP
}
dm=auto history_enabled=0 extras=0 check=0 restore=0 restore_login=0 yes=0
for arg; do
 case "$arg" in
 --tty) dm="tty";; --dm=sddm|--dm=ly|--dm=tuigreet|--dm=tty) dm=${arg#*=};; --clipboard) history_enabled=1;; --extras) extras=1;;
 --yes) yes=1;; --restore-login) restore_login=1;; --check) check=1;; --restore) restore=1;; --help|-h) usage; exit;;
 *) die "Unknown option $arg";;
 esac
done
(( EUID != 0 )) || die "Run as your desktop user without sudo. The script invokes sudo as needed."
cfg=$HOME/.config
state=$HOME/.local/state/mango-install
files=(mango/config.conf mango/start.sh mango/keys.txt noctalia/90-mango-install.toml kitty/kitty.conf xdg-desktop-portal/mango-portals.conf)
# Recover older backups without deploying obsolete configuration files.
legacy_files=(waybar/config.jsonc waybar/style.css fuzzel/fuzzel.ini swaylock/config)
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
 local sibling="$cfg/noctalia/90-umbriel-install.toml"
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
 for f in "${files[@]}" "${legacy_files[@]}"; do
   [[ -f $backup/changed/$f ]] || continue
   mkdir -p "$backup/after/${f%/*}" "$cfg/${f%/*}"
   if exists "$cfg/$f"; then
     [[ ! -d $cfg/$f ]] || die "Directory at $cfg/$f"
     mv -T "$cfg/$f" "$backup/after/$f"
   fi
   if exists "$backup/before/$f"; then cp -a "$backup/before/$f" "$cfg/$f"; fi
   rm "$backup/changed/$f"
 done
 echo "Previous configuration restored. Displaced files are in $backup/after"
 if exists "$cfg/noctalia/90-umbriel-install.toml"; then
  echo "Review the shared Noctalia settings after restoring; the other installer has its own defaults."
 fi
}
# System recovery state is root-owned and separate from desktop backups.
login_state=/var/lib/mango-install/login
restore_login_state() {
 sudo bash -s -- "$login_state" <<'RECOVER'
set -eu
p=$1
[[ -d $p && ! -L $p ]] || { echo 'No login recovery record' >&2; exit 1; }
read -r unit < "$p/unit"
read -r target < "$p/target"
case "$unit" in greetd.service|sddm.service|ly@tty2.service|ly.service) ;; *) exit 1;; esac
[[ $target =~ ^[a-zA-Z0-9_.-]+\.target$ ]] || exit 1
systemctl disable "$unit"
if [[ -f $p/greetd.before ]]; then
 cp -a -- "$p/greetd.before" /etc/greetd/config.toml
 restorecon /etc/greetd/config.toml
fi
if [[ -f $p/getty-enabled ]]; then systemctl enable getty@tty2.service; fi
systemctl set-default "$target"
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
 local unit status listing active
 listing=$(systemctl list-unit-files --type=service --no-legend --no-pager) || die "Cannot inspect systemd units"
 active=$(systemctl list-units --type=service --state=active,activating --no-legend --no-pager --plain) || die "Cannot inspect active services"
 if exists /etc/systemd/system/display-manager.service; then return 0; fi
 while read -r unit status _; do
  case "$unit" in sddm.service|gdm.service|lightdm.service|greetd.service|lxdm.service|xdm.service|ly.service|ly@*.service)
   if [[ $status == enabled* || $status == linked* ]] || systemctl is-active --quiet "$unit"; then return 0; fi;;
  esac
 done <<< "$listing"
 while read -r unit _; do
  case "$unit" in sddm.service|gdm.service|lightdm.service|greetd.service|lxdm.service|xdm.service|ly.service|ly@*.service) return 0;; esac
 done <<< "$active"
 return 1
}
if existing_dm; then
 echo "Keeping the existing display manager and boot target."
 dm=keep
elif [[ $dm == auto ]]; then
 if [[ -t 0 && $yes == 0 ]]; then
  echo 'Select login manager: 1) greetd + tuigreet (default)  2) Ly  3) SDDM  4) manual TTY'
  while true; do
   read -r -p 'Choice [1]: ' choice || die 'No selection; use --dm=NAME'
   case "$choice" in ''|1) dm=tuigreet; break;; 2) dm=ly; break;; 3) dm=sddm; break;; 4) dm="tty"; break;; *) echo 'Choose 1-4';; esac
  done
 else dm=tuigreet; fi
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
core=(mango noctalia kitty thunar firefox google-noto-sans-cjk-fonts
 xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk slurp
 gnome-keyring gnome-keyring-pam
 pipewire pipewire-libs pipewire-pulseaudio pipewire-alsa wireplumber
 NetworkManager NetworkManager-wifi bluez polkit gvfs udisks2 xdg-user-dirs xdg-utils
 xorg-x11-server-Xwayland mesa-dri-drivers python3)
optional=(mango-contrib dbus-tools
 mesa-vulkan-drivers alsa-utils pipewire-utils upower
 thunar-volman tumbler gvfs-mtp gvfs-gphoto2 gvfs-smb file-roller
 wlr-randr papirus-icon-theme adw-gtk3-theme
 google-noto-sans-fonts google-noto-color-emoji-fonts jetbrains-mono-fonts
 dejavu-sans-mono-fonts nano git unzip zip bash-completion libnotify)
if (( setup_tuned )); then core+=(tuned tuned-ppd); fi
case "$dm" in
 sddm) core+=(sddm); optional+=(sddm-wayland-generic sddm-themes);;
 ly) core+=(ly ly-selinux);;
 tuigreet) core+=(greetd tuigreet greetd-selinux);;
esac
if [[ $dm =~ ^(sddm|ly|tuigreet)$ ]]; then core+=(policycoreutils); fi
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
 echo "RPM Fusion Free/Nonfree will be enabled at install time; --check does not alter repository settings."
else
 echo 'Repository setup: RPM Fusion Free and Nonfree.'
 (( yes )) || ask 'Proceed with repository setup?' || exit 1
 sudo dnf install "${dnf_args[@]}" dnf5-plugins "${fusion_urls[@]}"
 sudo dnf config-manager setopt rpmfusion-free.enabled=1 rpmfusion-free-updates.enabled=1 rpmfusion-nonfree.enabled=1 rpmfusion-nonfree-updates.enabled=1
fi
sudo dnf --refresh makecache
# Resolve exact names (including Thunar capitalization) before installing.
catalog=$({ sudo dnf -q repoquery --available --queryformat $'%{name}\n' && rpm -qa --qf $'%{NAME}\n'; } | sort -u)
[[ -n $catalog ]] || die "Empty DNF catalog"
declare -A available=()
while read -r p; do
 [[ $p =~ ^[a-zA-Z0-9+_.-]+$ ]] || continue
 available[${p,,}]=$p
done <<< "$catalog"
packages=() missing=() skipped=()
for p in "${core[@]}"; do
 if [[ -n ${available[${p,,}]:-} ]]; then packages+=("${available[${p,,}]}"); else missing+=("$p"); fi
done
for p in "${optional[@]}"; do
 if [[ -n ${available[${p,,}]:-} ]]; then packages+=("${available[${p,,}]}"); else skipped+=("$p"); fi
done
echo "Packages: ${packages[*]}"
echo "Unavailable optional packages (non-fatal): ${skipped[*]:-none}"
(( ! ${#missing[@]} )) || die "Missing required packages: ${missing[*]}. Check Fedora and updates repositories (target Fedora 45)."
if [[ $dm =~ ^(sddm|ly|tuigreet)$ ]]; then echo "$dm will be enabled for the next boot after validation."; fi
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
 if exists "$cfg/$f"; then
  [[ -f $cfg/$f && ! -L $cfg/$f ]] || die "Refusing nonregular file or link $cfg/$f"
  echo "Will back up and replace $cfg/$f"
 fi
done
(( yes )) || ask "Install packages and deploy the listed desktop settings?" || exit 1
sudo dnf install "${dnf_args[@]}" "${packages[@]}"
for cmd in mango noctalia kitty wpctl thunar slurp; do
 command -v "$cmd" >/dev/null || die "Missing executable $cmd"
done
[[ -f /usr/share/wayland-sessions/mango.desktop ]] || die "Missing packaged Mango session"
mkdir -p "$state"
backup=$(mktemp -d "$state/run.XXXXXXXX")
stage=$backup/new
mkdir -p "$backup/changed"
for f in "${files[@]}"; do mkdir -p "$stage/${f%/*}"; done
echo "Staging in $backup"
cat > "$stage/mango/config.conf" <<'CONF'
env=XDG_CURRENT_DESKTOP,mango
env=XDG_SESSION_TYPE,wayland
env=TERMINAL,kitty
exec_once=bash ~/.config/mango/start.sh
border_px=2
border_radius=9
border_color=0x45475aff
focus_color=0xcba6f7ff
root_color=0x1e1e2eff
gap_inner_horizontal=6
gap_inner_vertical=6
gap_outer_horizontal=10
gap_outer_vertical=10
animations=1
layer_animations=0
tap_to_click=1
tag_num=9
bind=SUPER,t,spawn,kitty
bind=SUPER,d,spawn,noctalia msg panel-toggle launcher
bind=SUPER,e,spawn,thunar
bind=SUPER,b,spawn,firefox
bind=SUPER,q,killclient
bind=SUPER,f,togglefullscreen
bind=SUPER,space,togglefloating
bind=SUPER,Tab,switch_layout
bind=SUPER,o,toggleoverview
bind=SUPER,l,spawn,noctalia msg session lock
bind=SUPER,n,spawn,noctalia msg panel-toggle control-center notifications
bind=SUPER,s,spawn,noctalia msg panel-toggle control-center
bind=SUPER,comma,spawn,noctalia msg settings-toggle
bind=SUPER,w,spawn,noctalia msg panel-toggle wallpaper
bind=SUPER+SHIFT,r,reload_config
bind=SUPER+SHIFT,q,quit
bind=SUPER,F1,spawn_shell,kitty --hold cat ~/.config/mango/keys.txt
bind=NONE,Print,spawn,noctalia msg screenshot-region
bind=SUPER,Print,spawn,noctalia msg screenshot-fullscreen all
bind=NONE,XF86AudioRaiseVolume,spawn,noctalia msg volume-up
bind=NONE,XF86AudioLowerVolume,spawn,noctalia msg volume-down
bind=NONE,XF86AudioMute,spawn,noctalia msg volume-mute
bind=NONE,XF86AudioMicMute,spawn,noctalia msg mic-mute
bind=NONE,XF86MonBrightnessUp,spawn,noctalia msg brightness-up
bind=NONE,XF86MonBrightnessDown,spawn,noctalia msg brightness-down
bind=NONE,XF86AudioPlay,spawn,noctalia msg media toggle
bind=NONE,XF86AudioNext,spawn,noctalia msg media next
bind=NONE,XF86AudioPrev,spawn,noctalia msg media previous
mousebind=SUPER,btn_left,moveresize,curmove
mousebind=SUPER,btn_right,moveresize,curresize
CONF
{
 for i in {1..9}; do
  echo "tag_rule=id:$i,layout_name:tile"
  echo "bind=SUPER,$i,view,$i,0"
  echo "bind=SUPER+SHIFT,$i,tag,$i,0"
 done
 for direction in Left Right Up Down; do
  echo "bind=SUPER,$direction,focusdir,${direction,,}"
  echo "bind=SUPER+SHIFT,$direction,move_client,${direction,,}"
 done
 if (( history_enabled )); then
  echo 'bind=SUPER,v,spawn,noctalia msg panel-toggle clipboard'
 fi
} >> "$stage/mango/config.conf"
cat > "$stage/mango/keys.txt" <<'KEYS'
MangoWM  |  Super is the Windows key
Super + T / D / E / B     Terminal / apps / files / Firefox
Super + arrows / Shift+arrows Focus / move window
Super + 1-9 / Shift+1-9       View workspace / move window there
Super + Tab / O               Cycle layouts / overview
Super + Space / F / Q         Float / fullscreen / close
Super + N / L                 Notifications / lock
Super + S / comma / W         Control center / settings / wallpaper
Super + Shift + R / Q         Reload configuration / exit session
Print / Super + Print         Save region / save all screens in ~/Pictures/Screenshots
Super + F1                    Show this help
Wallpaper                     Select in Noctalia (Super + W)
Check audio with wpctl status and displays with wlr-randr if installed.
KEYS
cat > "$stage/mango/start.sh" <<'START'
#!/usr/bin/env bash
export XDG_CURRENT_DESKTOP=mango XDG_SESSION_TYPE=wayland TERMINAL=kitty
vars=(WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE TERMINAL)
[[ -z ${DISPLAY:-} ]] || vars+=(DISPLAY)
if command -v dbus-update-activation-environment >/dev/null; then
 dbus-update-activation-environment --systemd "${vars[@]}"
else
 systemctl --user import-environment "${vars[@]}"
fi
systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service
noctalia &
START
if (( history_enabled )); then
 echo 'Super + V                     Noctalia clipboard history' >> "$stage/mango/keys.txt"
fi
noctalia_defaults > "$stage/noctalia/90-mango-install.toml"
cat > "$stage/kitty/kitty.conf" <<'KIT'
font_family monospace
font_size 12
window_padding_width 10
background #1e1e2e
foreground #cdd6f4
cursor #f5e0dc
selection_background #585b70
enable_audio_bell no
KIT
cat > "$stage/xdg-desktop-portal/mango-portals.conf" <<'PORTAL'
[preferred]
default=gtk
org.freedesktop.impl.portal.ScreenCast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
org.freedesktop.impl.portal.Secret=gnome-keyring
PORTAL
# Validate syntax and Noctalia's own configuration schema before deployment.
# Its validator reports advisory warnings on stdout/stderr even on success.
noctalia config validate "$stage/noctalia/90-mango-install.toml" ||
 die "Noctalia rejected the staged configuration; desktop files are unchanged."
bash -n "$stage/mango/start.sh"
mango -c "$stage/mango/config.conf" -p || die "Mango rejected the staged configuration"
check_shared_noctalia
for f in "${files[@]}"; do
 mkdir -p "$cfg/${f%/*}" "$backup/before/${f%/*}" "$backup/changed/${f%/*}"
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
if [[ $dm =~ ^(sddm|ly|tuigreet)$ ]]; then
 systemctl get-default > "$backup/previous-target"
 case "$dm" in
  sddm) unit=sddm.service;;
  ly)
   if systemctl cat ly@tty2.service >/dev/null 2>&1; then unit=ly@tty2.service
   elif systemctl cat ly.service >/dev/null 2>&1; then unit=ly.service
   else die 'No supported Ly service found'; fi;;
  tuigreet) unit=greetd.service;;
 esac
 systemctl cat "$unit" >/dev/null || die "Missing service $unit"
 if existing_dm; then die 'A display manager was enabled during installation; leaving it untouched'; fi
 # Save the previous state before any privileged login changes.
 sudo bash -s -- "$login_state" "$unit" <<'SAVE'
set -eu
p=$1; unit=$2
install -d -m 0700 /var/lib/mango-install
mkdir -m 0700 "$p" || { echo 'Existing recovery record; use --restore-login first' >&2; exit 1; }
trap 'rm -rf -- "$p"' ERR
printf '%s\n' "$unit" > "$p/unit"
systemctl get-default > "$p/target"
if [[ $unit == greetd.service ]]; then cp -a /etc/greetd/config.toml "$p/greetd.before"; fi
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
   restore_login_state || echo 'Rollback incomplete: run --restore-login from a TTY.' >&2
  fi
  exit "$rc"
 }
 trap login_exit EXIT
 trap 'exit 130' INT
 trap 'exit 143' TERM
 if [[ $dm == tuigreet ]]; then
  command -v tuigreet >/dev/null || die 'Missing tuigreet executable'
  greeter=$(sudo python3 -c 'import tomllib; print(tomllib.load(open("/etc/greetd/config.toml","rb"))["default_session"]["user"])')
  if [[ ! $greeter =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ || $greeter == root ]] || ! id "$greeter" >/dev/null; then
   die 'Cannot identify packaged greetd greeter account'
  fi
  [[ $(id -u "$greeter") != 0 ]] || die 'Greeter must not be root'
  # No --remember: avoid persistent username cache and permission issues.
  sudo install -o root -g root -m 644 /dev/stdin /etc/greetd/config.toml <<CONF
[terminal]
vt = 1
[default_session]
command = "/usr/bin/tuigreet --time --cmd mango"
user = "$greeter"
CONF
  sudo restorecon -v /etc/greetd/config.toml
 fi
 if [[ $unit == ly@tty2.service ]] && sudo test -f "$login_state/getty-enabled"; then
  sudo systemctl disable getty@tty2.service
 fi
 sudo systemctl enable "$unit"
 sudo systemctl set-default graphical.target
 login_pending=0
 trap - EXIT INT TERM
 echo "Reboot when ready. Selected login manager: $dm ($unit)."
 echo 'To reverse login changes from a TTY: ./mango_install.sh --restore-login'
 echo 'SELinux remains enabled. Inspect journalctl -b and sudo ausearch -m AVC -ts boot if login fails.'

else
 echo "Select Mango at login or run mango from a local text console."
fi
cat "$cfg/mango/keys.txt"
echo "Backup directory: $backup"
echo "Test Super+L, password unlock and suspend/resume before relying on automatic locking."
echo "Existing Noctalia GUI settings may override installer defaults; check Security and Clipboard in Settings."
echo "Old desktop packages are not uninstalled automatically; log out before starting the new session."
