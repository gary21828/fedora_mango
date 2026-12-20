#!/usr/bin/env bash
# Fedora 45 Minimal • MangoWM desktop. Run as the intended desktop user.
set -Eeuo pipefail
umask 077
die() { echo "Error: $*" >&2; exit 1; }
ask() { local reply; read -r -p "$1 [y/N] " reply && [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]; }
usage() {
cat <<'HELP'
bash mango_install.sh [--dm=sddm|ly|tuigreet|tty] [--tty] [--clipboard] [--extras] [--check]
  --dm=NAME    Select login manager without a menu (default: interactive)
  --tty        Alias for --dm=tty; leave boot target unchanged
  --clipboard  Store clipboard history on disk (may include secrets)
  --extras     Include LibreOffice, Flatpak and additional utilities
  --check      Refresh DNF metadata and preview packages only
  --restore    Undo the most recent configuration deployment, keeping edits
  --yes        Accept installation confirmation (not recovery)
  --restore-login  Restore the previous login manager configuration from a TTY
  --help       Show this message
Requires a local Fedora 45 RPM installation, internet and sudo.
--restore leaves RPMs, services, user directories and boot settings in place.
--restore-login reverses login service, greetd configuration and boot target changes.
HELP
}
dm=auto history_enabled=0 extras=0 check=0 restore=0 restore_login=0 yes=0
for arg; do
 case "$arg" in
 --tty) dm=tty;; --dm=sddm|--dm=ly|--dm=tuigreet|--dm=tty) dm=${arg#*=};; --clipboard) history_enabled=1;; --extras) extras=1;;
 --yes) yes=1;; --restore-login) restore_login=1;; --check) check=1;; --restore) restore=1;; --help|-h) usage; exit;;
 *) die "Unknown option $arg";;
 esac
done
(( EUID != 0 )) || die "Run as your desktop user without sudo. The script invokes sudo as needed."
cfg=$HOME/.config
state=$HOME/.local/state/mango-install
files=(mango/config.conf mango/start.sh mango/keys.txt waybar/config.jsonc waybar/style.css kitty/kitty.conf fuzzel/fuzzel.ini swaylock/config xdg-desktop-portal/mango-portals.conf)
exists() { [[ -e $1 || -L $1 ]]; }
restore_files() {
 local f
 for f in "${files[@]}"; do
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
source /etc/os-release
[[ $ID == fedora && ${VERSION_ID:-} == 45 && ! -e /run/ostree-booted && -d /run/systemd/system ]] || die "Use a booted, non-Atomic Fedora 45 system"
mkdir -p "$state"
log=$(mktemp "$state/install.XXXXXXXX.log")
exec > >(tee -a "$log") 2>&1
echo "Log: $log"
echo "Detected $PRETTY_NAME"
command -v sudo >/dev/null || die "Install sudo and authorize this user first"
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
   case "$choice" in ''|1) dm=tuigreet; break;; 2) dm=ly; break;; 3) dm=sddm; break;; 4) dm=tty; break;; *) echo 'Choose 1-4';; esac
  done
 else dm=tuigreet; fi
fi
echo "Login manager choice: $dm"
core=(mango waybar kitty fuzzel thunar firefox swaybg swaylock swayidle SwayNotificationCenter
 grim slurp wl-clipboard xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk
 pipewire pipewire-pulseaudio pipewire-alsa wireplumber pavucontrol
 NetworkManager NetworkManager-wifi network-manager-applet nm-connection-editor
 bluez blueman polkit lxqt-policykit gvfs udisks2 xdg-user-dirs xdg-utils
 xorg-x11-server-Xwayland mesa-dri-drivers brightnessctl playerctl qt6-qtwayland python3)
optional=(mango-contrib cliphist gnome-keyring gnome-keyring-pam dbus-tools
 mesa-vulkan-drivers alsa-utils pipewire-utils pipewire-plugin-bluez upower
 thunar-volman tumbler gvfs-mtp gvfs-gphoto2 gvfs-smb file-roller
 wlr-randr gammastep nwg-look papirus-icon-theme adw-gtk3-theme
 google-noto-sans-fonts google-noto-emoji-color-fonts jetbrains-mono-fonts
 dejavu-sans-mono-fonts mousepad mpv imv btop nano git unzip zip bash-completion libnotify)
case "$dm" in
 sddm) core+=(sddm); optional+=(sddm-wayland-generic sddm-themes);;
 ly) core+=(ly ly-selinux);;
 tuigreet) core+=(greetd tuigreet greetd-selinux);;
esac
if [[ $dm =~ ^(sddm|ly|tuigreet)$ ]]; then core+=(policycoreutils); fi
if (( history_enabled )); then core+=(cliphist); fi
if (( extras )); then optional+=(libreoffice flatpak gnome-disk-utility gnome-calculator evince fastfetch); fi
sudo -v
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
echo "Unavailable extras: ${skipped[*]:-none}"
(( ! ${#missing[@]} )) || die "Missing required packages: ${missing[*]}. Check Fedora and updates repositories (target Fedora 45)."
if [[ $dm =~ ^(sddm|ly|tuigreet)$ ]]; then echo "$dm will be enabled for the next boot after validation."; fi
echo "NetworkManager and Bluetooth will be enabled. Automatic locking after 5 minutes."
(( ! history_enabled )) || echo "Clipboard history enabled. Clear it with cliphist wipe."
(( ! check )) || exit 0
for f in "${files[@]}"; do
 if exists "$cfg/$f"; then
  [[ -f $cfg/$f && ! -L $cfg/$f ]] || die "Refusing nonregular file or link $cfg/$f"
  echo "Will back up and replace $cfg/$f"
 fi
done
(( yes )) || ask "Install packages and deploy the listed desktop settings?" || exit 1
dnf_args=()
(( ! yes )) || dnf_args+=(-y)
sudo dnf install "${dnf_args[@]}" "${packages[@]}"
for cmd in mango waybar kitty fuzzel swaync wpctl thunar; do
 command -v "$cmd" >/dev/null || die "Missing executable $cmd"
done
[[ -x /usr/libexec/lxqt-policykit-agent ]] || die "Missing LXQt Polkit agent"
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
tap_to_click=1
tag_num=9
bind=SUPER,Return,spawn,kitty
bind=SUPER,d,spawn,fuzzel
bind=SUPER,e,spawn,thunar
bind=SUPER,b,spawn,firefox
bind=SUPER,q,killclient
bind=SUPER,f,togglefullscreen
bind=SUPER,space,togglefloating
bind=SUPER,Tab,switch_layout
bind=SUPER,o,toggleoverview
bind=SUPER,l,spawn,swaylock -f
bind=SUPER,n,spawn,swaync-client -t
bind=SUPER+SHIFT,r,reload_config
bind=SUPER+SHIFT,q,quit
bind=SUPER,F1,spawn_shell,kitty --hold cat ~/.config/mango/keys.txt
bind=NONE,Print,spawn_shell,area=$(slurp) && grim -g "$area" - | wl-copy --type image/png
bind=SUPER,Print,spawn_shell,grim "$HOME/Pictures/Screenshots/$(date +%F-%H%M%S).png"
bind=NONE,XF86AudioRaiseVolume,spawn,wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+
bind=NONE,XF86AudioLowerVolume,spawn,wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-
bind=NONE,XF86AudioMute,spawn,wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
bind=NONE,XF86AudioMicMute,spawn,wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle
bind=NONE,XF86MonBrightnessUp,spawn,brightnessctl set +5%
bind=NONE,XF86MonBrightnessDown,spawn,brightnessctl -n 1 set 5%-
bind=NONE,XF86AudioPlay,spawn,playerctl play-pause
bind=NONE,XF86AudioNext,spawn,playerctl next
bind=NONE,XF86AudioPrev,spawn,playerctl previous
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
  echo 'bind=SUPER,v,spawn_shell,item=$(cliphist list | fuzzel --dmenu) && echo "$item" | cliphist decode | wl-copy'
 fi
} >> "$stage/mango/config.conf"
cat > "$stage/mango/keys.txt" <<'KEYS'
MangoWM  |  Super is the Windows key
Super + Enter / D / E / B     Terminal / apps / files / Firefox
Super + arrows / Shift+arrows Focus / move window
Super + 1-9 / Shift+1-9       View workspace / move window there
Super + Tab / O               Cycle layouts / overview
Super + Space / F / Q         Float / fullscreen / close
Super + N / L                 Notifications / lock
Super + Shift + R / Q         Reload configuration / exit session
Print / Super + Print         Copy region / save screen in ~/Pictures/Screenshots
Super + F1                    Show this help
Wallpaper                     ~/Pictures/Wallpapers/wallpaper.jpg
Check audio with wpctl status and displays with wlr-randr if installed.
KEYS
cat > "$stage/mango/start.sh" <<'START'
#!/usr/bin/env bash
export XDG_CURRENT_DESKTOP=mango XDG_SESSION_TYPE=wayland
vars=(WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE)
[[ -z ${DISPLAY:-} ]] || vars+=(DISPLAY)
if command -v dbus-update-activation-environment >/dev/null; then
 dbus-update-activation-environment --systemd "${vars[@]}"
else
 systemctl --user import-environment "${vars[@]}"
fi
systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service
wall=$HOME/Pictures/Wallpapers/wallpaper.jpg
if [[ -r $wall ]]; then swaybg -i "$wall" -m fill &
else swaybg -c '#1e1e2e' &
fi
waybar -c "$HOME/.config/waybar/config.jsonc" -s "$HOME/.config/waybar/style.css" &
swaync &
nm-applet --indicator &
blueman-applet &
/usr/libexec/lxqt-policykit-agent &
swayidle -w timeout 300 'swaylock -f' before-sleep 'swaylock -f' &
START
if (( history_enabled )); then
 echo 'Super + V                     Clipboard history (cliphist wipe clears it)' >> "$stage/mango/keys.txt"
 cat >> "$stage/mango/start.sh" <<'CLIP'
wl-paste --type text --watch cliphist store &
wl-paste --type image --watch cliphist store &
CLIP
fi
cat > "$stage/waybar/config.jsonc" <<'BAR'
{
 "layer":"top", "position":"top", "height":34, "spacing":8,
 "modules-left":["custom/apps","mango/workspaces"],
 "modules-center":["clock"],
 "modules-right":["tray","network","pulseaudio","battery","custom/alerts","custom/lock"],
 "custom/apps":{"format":"Apps","on-click":"fuzzel"},
 "mango/workspaces":{"format":"{icon}","on-click":"activate","hide-empty":false},
 "ext/workspaces":{"format":"{name}","on-click":"activate"},
 "tray":{"spacing":8},
 "clock":{"format":"{:%a  %d %b   %H:%M}","tooltip-format":"{calendar}"},
 "network":{"format-wifi":"{essid}","format-ethernet":"LAN","format-disconnected":"Offline","max-length":16,"on-click":"nm-connection-editor"},
 "pulseaudio":{"format":"Vol {volume}%","format-muted":"Muted","on-click":"pavucontrol","on-click-right":"wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"},
 "battery":{"format":"Bat {capacity}%","format-charging":"+ {capacity}%"},
 "custom/alerts":{"format":"Inbox","on-click":"swaync-client -t"},
 "custom/lock":{"format":"Lock","on-click":"swaylock -f"}
}
BAR
if ! rpm -ql waybar | grep -E '/waybar-mango-workspaces\.5(\.|$)' >/dev/null; then
 sed -i '/modules-left/s|mango/workspaces|ext/workspaces|' "$stage/waybar/config.jsonc"
fi
cat > "$stage/waybar/style.css" <<'CSS'
* { font-family: "Noto Sans", sans-serif; font-size: 13px; min-height: 0; }
window#waybar { background: #1e1e2e; color: #cdd6f4; }
#custom-apps, #custom-lock, #custom-alerts, #network, #battery, #pulseaudio { padding: 0 7px; }
#custom-apps, #clock { color: #cba6f7; font-weight: bold; }
#network { color: #a6e3a1; }
#pulseaudio { color: #89b4fa; }
#workspaces button { padding: 0 7px; margin: 4px 2px; border-radius: 6px; color: #bac2de; background: #313244; }
#workspaces button.active { color: #11111b; background: #cba6f7; }
#workspaces button.urgent { background: #f38ba8; color: #11111b; }
CSS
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
cat > "$stage/fuzzel/fuzzel.ini" <<'APP'
[main]
font=monospace:size=12
terminal=kitty -e
width=40
lines=10
[colors]
background=1e1e2eff
text=cdd6f4ff
match=f9e2afff
selection=313244ff
selection-text=cba6f7ff
selection-match=f9e2afff
border=cba6f7ff
[border]
width=2
radius=12
APP
cat > "$stage/swaylock/config" <<'LOCK'
color=1e1e2e
ring-color=cba6f7
inside-color=313244
key-hl-color=89b4fa
text-color=cdd6f4
ring-wrong-color=f38ba8
show-failed-attempts
LOCK
cat > "$stage/xdg-desktop-portal/mango-portals.conf" <<'PORTAL'
[preferred]
default=gtk
org.freedesktop.impl.portal.ScreenCast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
PORTAL
python3 -m json.tool "$stage/waybar/config.jsonc" >/dev/null
bash -n "$stage/mango/start.sh"
mango -c "$stage/mango/config.conf" -p || die "Mango rejected the staged configuration"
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
sudo systemctl enable --now NetworkManager.service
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
  [[ $greeter =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ && $greeter != root ]] && id "$greeter" >/dev/null || die 'Cannot identify packaged greetd greeter account'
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
echo "Test Super+L and password unlock before relying on automatic locking."
