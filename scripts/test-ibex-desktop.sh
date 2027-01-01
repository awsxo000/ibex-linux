#!/bin/sh
# Testes locais das correções do ibex-desktop (28/12/2026):
# Kickoff seguindo o tema, prompt do bash, fastfetch sem
# "(base Alpine...)", Discover só Flatpak de fábrica
# e Plymouth independente de KDE/GNOME (pacote comum
# ibex-wallpapers). Sem VM: Plasma/dbus-send e
# kwriteconfig6 são stubs que registram a chamada; o que só
# o boot/sessão real prova fica fora daqui.
#
# Uso: sh scripts/test-ibex-desktop.sh
set -u

cd "$(dirname "$0")/.."
DISTRO=$PWD
PKG=$DISTRO/packages-src/ibex-desktop
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok - $1"; }
not_ok() {
	fail=$((fail + 1))
	echo "FALHOU - $1" >&2
	[ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /' >&2
}
assert_contains() { # desc texto trecho
	case "$2" in
	*"$3"*) ok "$1" ;;
	*) not_ok "$1 (sem '$3')" "$2" ;;
	esac
}
assert_not_contains() { # desc texto trecho
	case "$2" in
	*"$3"*) not_ok "$1 (não devia conter '$3')" "$2" ;;
	*) ok "$1" ;;
	esac
}

# --- Kickoff: Breeze decide a cor, script só migra ---
# breeze (painel claro) -> quadrados escuros; breeze-dark
# (painel escuro) -> claros, como start-here-kde nos dois
# temas de ícones. Temas globais declaram painel+ícones
# casados. O script não lê mais o kdeglobals: só migra o
# ícone antigo/padrão para start-here-kde.
mkdir -p "$TMP/bin" "$TMP/home/.config"
cat > "$TMP/bin/dbus-send" <<'EOF'
#!/bin/sh
# Stub: registra os argumentos e responde como o Plasma.
printf '%s\n' "$*" >> "$STUB_LOG"
echo "   string \"${STUB_RESULT:-applied:1}\""
EOF
cat > "$TMP/bin/kwriteconfig6" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_LOG"
EOF
chmod +x "$TMP/bin/dbus-send" "$TMP/bin/kwriteconfig6"

kickoff_once() {
	: > "$TMP/stub.log"
	HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" \
		STUB_LOG="$TMP/stub.log" \
		sh "$PKG/ibex-kickoff-icon" --once
	echo "rc=$?"
	cat "$TMP/stub.log"
}

out=$(kickoff_once)
assert_contains "migra p/ start-here-kde via Plasma" "$out" \
	"var wanted = 'start-here-kde'"
assert_contains "aplica via Plasma (evaluateScript)" "$out" \
	"org.kde.PlasmaShell.evaluateScript"
assert_not_contains "sem variante por esquema de cores" "$out" \
	"wanted = 'ibex-menu"

# Ícone manual: Plasma responde "manual", script sai com 2
# e não cai para edição de arquivo.
out=$(: > "$TMP/stub.log"
	HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" \
		STUB_LOG="$TMP/stub.log" STUB_RESULT=manual \
		sh "$PKG/ibex-kickoff-icon" --once
	echo "rc=$?"
	cat "$TMP/stub.log")
assert_contains "ícone manual respeitado (rc=2)" "$out" "rc=2"
assert_not_contains "ícone manual sem kwriteconfig6" "$out" "--key icon"

# Sem Plasma (dbus-send falha): fallback grava no appletsrc.
cat > "$TMP/bin/dbus-send" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$TMP/bin/dbus-send"
cat > "$TMP/home/.config/plasma-org.kde.plasma.desktop-appletsrc" <<'EOF'
[Containments][1][Applets][2]
plugin=org.kde.plasma.kickoff

[Containments][1][Applets][2][Configuration][General]
icon=ibex-menu-light
EOF
: > "$TMP/stub.log"
HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" STUB_LOG="$TMP/stub.log" \
	sh "$PKG/ibex-kickoff-icon" --once
out=$(cat "$TMP/stub.log")
assert_contains "fallback migra o arquivo p/ start-here-kde" "$out" \
	"--key icon start-here-kde"

# Arquivos do Breeze: cor fixa certa em cada tema, defaults
# com painel+ícones casados, replaces p/ sobrescrever.
apkbuild=$(cat "$PKG/APKBUILD")
assert_contains "replaces cobre breeze-icons/plasma-workspace" \
	"$apkbuild" 'replaces="breeze-icons plasma-workspace"'
assert_contains "start-here-kde instalado nos dois temas" "$apkbuild" \
	'/usr/share/icons/$theme/places/$size/start-here-kde.svg'
assert_contains "breeze = quadrados escuros (#1d1b1d)" \
	"$(cat "$PKG/icons/start-here-kde-breeze.svg")" 'stroke="#1d1b1d"'
assert_contains "breeze-dark = quadrados claros (#f2f2f2)" \
	"$(cat "$PKG/icons/start-here-kde-breeze-dark.svg")" 'stroke="#f2f2f2"'
assert_not_contains "sem ColorScheme-Text (cor fixa)" \
	"$(cat "$PKG/icons/start-here-kde-breeze.svg" \
		"$PKG/icons/start-here-kde-breeze-dark.svg")" "ColorScheme-Text"
light_defaults=$(cat "$PKG/breeze-lookandfeel-light.defaults")
assert_contains "Breeze claro: painel breeze-light" \
	"$light_defaults" "name=breeze-light"
assert_contains "Breeze claro: ícones breeze" \
	"$light_defaults" "Theme=breeze"
dark_defaults=$(cat "$PKG/breeze-lookandfeel-dark.defaults")
assert_contains "Breeze Dark: painel breeze-dark" \
	"$dark_defaults" "name=breeze-dark"
assert_contains "Breeze Dark: ícones breeze-dark" \
	"$dark_defaults" "Theme=breeze-dark"
assert_contains "Breeze Dark: esquema BreezeDark" \
	"$dark_defaults" "ColorScheme=BreezeDark"

# --- Prompt: só troca padrão/fallback, respeita o do usuário ---
prompt_ps1() { # PS1-inicial -> PS1-final (bash interativo)
	bash --norc -i -c '
		PS1=$1
		. "$2"
		printf "%s" "$PS1"
	' _ "$1" "$PKG/ibex-prompt.sh" 2>/dev/null
}
out=$(prompt_ps1 '\s-\v\$ ')
[ "$out" = '\u@\h:\w\$ ' ] \
	&& ok "prompt bash-5.3\$ vira usuário@host:pasta" \
	|| not_ok "prompt padrão não corrigido" "$out"
out=$(prompt_ps1 '\h:\w\$ ')
[ "$out" = '\u@\h:\w\$ ' ] \
	&& ok "fallback do Alpine ganha usuário" \
	|| not_ok "fallback do Alpine não corrigido" "$out"
out=$(prompt_ps1 'meu-prompt> ')
[ "$out" = 'meu-prompt> ' ] \
	&& ok "PS1 próprio do usuário preservado" \
	|| not_ok "PS1 próprio foi sobrescrito" "$out"

# --- Fastfetch: OS sem "(base Alpine...)", logo só desenho ---
out=$(python3 - "$DISTRO/packages-src/ibex-wallpapers/fastfetch-config.jsonc" <<'PY'
import json, re, sys
text = open(sys.argv[1]).read()
text = re.sub(r'(?m)^\s*//.*$', '', text)
cfg = json.loads(text)
os_mod = [m for m in cfg['modules'] if isinstance(m, dict) and m.get('type') == 'os']
print(os_mod[0]['format'] if os_mod else 'SEM-MODULO-OS')
print(cfg['logo']['source'])
PY
)
assert_contains "fastfetch OS = nome versão arch" "$out" \
	"{name} {version-id} {arch}"
assert_not_contains "fastfetch sem pretty-name/base" "$out" "pretty"
logo=$(cat "$DISTRO/packages-src/ibex-wallpapers/fastfetch-logo.txt")
assert_not_contains "logo fastfetch sem texto abaixo" "$logo" "Linux"
assert_contains "logo fastfetch e IX variante C" "$logo" '██████╗ ██╗  ██╗'
assert_contains "logo fastfetch chevron verde-vivo" "$logo" '$2>$1'
theme=$(cat "$DISTRO/packages-src/ibex-wallpapers/ibex.plymouth")
assert_contains "plymouth tema ibex two-step" "$theme" "ModuleName=two-step"
assert_contains "plymouth fundo verde-petroleo escuro" "$theme" "BackgroundStartColor=0x07120f"
assert_contains "plymouth watermark centrado" "$theme" "WatermarkHorizontalAlignment=.5"
assert_contains "plymouth bode menor (watermark 128px)" \
	"$(cat "$DISTRO/packages-src/ibex-wallpapers/APKBUILD")" \
	'install -Dm644 "$srcdir/ibex-logo-128.png"'
assert_not_contains "plymouth sem watermark 256px" \
	"$(cat "$DISTRO/packages-src/ibex-wallpapers/APKBUILD")" \
	'install -Dm644 "$srcdir/ibex-logo-256.png"'
wall=$(cat "$DISTRO/packages-src/ibex-wallpapers/APKBUILD")
assert_contains "IX instalada como ibex-ix (Settings/KInfoCenter)" "$wall" "apps/ibex-ix.png"
assert_contains "distributor-logo p/ GNOME" "$wall" "apps/distributor-logo.png"
assert_contains "bode instalada como ibex-logo" "$wall" "apps/ibex-logo.png"

# --- Discover só Flatpak de fábrica (Wilson, 29/12/2026) ---
# Backend APK, AppStream externo e Featured apk:// aposentados;
# pilha Flatpak no depends e env/pin instalados pelo pacote,
# sem depender do Nix.
apkbuild=$(cat "$PKG/APKBUILD")
assert_contains "depends com backend Flatpak" "$apkbuild" \
	"discover-backend-flatpak"
assert_contains "depends com pilha Flatpak" "$apkbuild" \
	"flatpak flatpak-kcm flatpak-polkit"
# Negativas no depends: sem elas o install_if discover+fwupd
# puxa o backend fwupd e o apk del não o remove (VM 29/12/2026).
for backend in apk fwupd sysupdate; do
	assert_contains "depends proíbe backend $backend" "$apkbuild" \
		"!discover-backend-$backend"
done
if grep -Eq '(^|[[:space:]])discover-backend-(apk|fwupd|sysupdate)([[:space:]]|$)' \
	"$PKG/APKBUILD"; then
	not_ok "backend indesejado como dependência positiva"
else
	ok "nenhum backend indesejado como dependência positiva"
fi
assert_not_contains "sem Featured apk://" "$apkbuild" "featured"
assert_not_contains "sem AppStream externo do backend APK" \
	"$apkbuild" "appstream"
assert_contains "env de fábrica em profile.d" "$apkbuild" \
	'"$pkgdir/etc/profile.d/ibex-nix.sh"'
assert_contains "env do Plasma de fábrica" "$apkbuild" \
	'"$pkgdir/etc/xdg/plasma-workspace/env/ibex-nix.sh"'
assert_contains "pin do Discover em /usr/bin" "$apkbuild" \
	'"$pkgdir/usr/bin/ibex-pin-discover"'
assert_contains "autostart do pin" "$apkbuild" \
	'"$pkgdir/etc/xdg/autostart/ibex-pin-discover.desktop"'
# Cópias do pacote = fonte única em modules/nix-home-manager/sistema/.
SISTEMA="$DISTRO/../ibex-installer-main/modules/nix-home-manager/sistema"
for pair in \
	"ibex-nix.sh etc/profile.d/ibex-nix.sh" \
	"ibex-nix-plasma-env.sh etc/xdg/plasma-workspace/env/ibex-nix.sh" \
	"ibex-pin-discover usr/bin/ibex-pin-discover" \
	"ibex-pin-discover.desktop etc/xdg/autostart/ibex-pin-discover.desktop"; do
	set -- $pair
	if cmp -s "$PKG/$1" "$SISTEMA/$2"; then
		ok "cópia $1 igual à fonte sistema/"
	else
		not_ok "cópia $1 divergiu de sistema/$2"
	fi
done
assert_contains "autostart chama /usr/bin/ibex-pin-discover" \
	"$(cat "$PKG/ibex-pin-discover.desktop")" \
	"Exec=/usr/bin/ibex-pin-discover"
assert_contains "Info Center AMD/Intel no depends" "$apkbuild" \
	"qt6-qtgraphs libva-utils mesa-vulkan-ati"

# --- Plymouth independente de KDE/GNOME (Wilson, 31/12/2026) ---
# A ativação mora no pacote comum ibex-wallpapers (presente
# nos dois desktops): pilha Plymouth no depends dele e
# post-install próprio. O meta-pacote KDE não duplica mais.
# Simulação: raiz KDE roda os dois post-installs; raiz GNOME
# roda só o do pacote comum (sem ibex-desktop) — as duas têm
# de terminar com Theme=ibex, splash no GRUB e rc limpo.
# IBEX_* sempre no TMP: sem eles os post-installs escreveriam
# no /etc real de quem roda o teste.
WALL=$DISTRO/packages-src/ibex-wallpapers
wall_apk=$(cat "$WALL/APKBUILD")
assert_contains "wallpapers pkgrel 9 (Plymouth comum)" "$wall_apk" "pkgrel=9"
assert_contains "wallpapers depende da pilha Plymouth" "$wall_apk" \
	"plymouth plymouth-themes plymouth-drm plymouth-openrc-plugin"
assert_contains "wallpapers declara post-install" "$wall_apk" \
	'install="$pkgname.post-install"'
[ -f "$WALL/ibex-wallpapers.post-install" ] \
	&& ok "ibex-wallpapers.post-install existe" \
	|| not_ok "ibex-wallpapers.post-install sumiu"
assert_contains "links throbber do spinner" "$wall_apk" "throbber-"
assert_contains "links animation do spinner" "$wall_apk" "animation-"
assert_contains "links capslock/entry/bullet/lock/keyboard" "$wall_apk" \
	"for img in capslock entry bullet lock keyboard"
assert_contains "desktop pkgrel 26 (sem duplicacao)" \
	"$(cat "$PKG/APKBUILD")" "pkgrel=26"
desktop_post=$(cat "$PKG/ibex-desktop.post-install")
assert_not_contains "desktop sem Theme=ibex duplicado" \
	"$desktop_post" "Theme=ibex"
assert_not_contains "desktop sem splash duplicado" \
	"$desktop_post" 'splash"'
assert_not_contains "desktop sem rc_verbose duplicado" \
	"$desktop_post" "rc_verbose=no"

plymouth_root() { # raiz desktop(kde|gnome): instala como o apk faria
	mkdir -p "$1/plymouth"
	printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet loglevel=3"\n' > "$1/grub"
	printf '#rc_verbose=no\n#rc_interactive="YES"\n' > "$1/rc.conf"
	printf 'Welcome to Alpine!\n' > "$1/motd"
	printf 'legado\n' > "$1/ibex-nix-profile.sh"
	printf 'legado\n' > "$1/ibex-nix-plasma.sh"
	IBEX_PLYMOUTH_CONF="$1/plymouth/plymouthd.conf" \
		IBEX_GRUB_DEFAULT="$1/grub" IBEX_RC_CONF="$1/rc.conf" \
		sh "$WALL/ibex-wallpapers.post-install"
	if [ "$2" = kde ]; then
		IBEX_ISSUE_FILE="$1/issue" IBEX_MOTD_FILE="$1/motd" \
			IBEX_LEGACY_PROFILE_ENV="$1/ibex-nix-profile.sh" \
			IBEX_LEGACY_PLASMA_ENV="$1/ibex-nix-plasma.sh" \
			sh "$PKG/ibex-desktop.post-install"
	fi
}

for desktop in kde gnome; do
	root="$TMP/$desktop"
	plymouth_root "$root" "$desktop"
	out=$(cat "$root/plymouth/plymouthd.conf" "$root/grub" "$root/rc.conf")
	assert_contains "$desktop: plymouthd.conf com Theme=ibex" \
		"$out" "Theme=ibex"
	assert_contains "$desktop: GRUB ganha splash" "$out" 'loglevel=3 splash"'
	assert_contains "$desktop: rc_verbose=no ativo" "$out" "rc_verbose=no"
	assert_contains "$desktop: rc_interactive desligado p/ o plugin" \
		"$out" 'rc_interactive="NO"'
	assert_not_contains "$desktop: sem EINFO_QUIET global (Esc/erro ficam)" \
		"$out" "EINFO_QUIET"
done
out=$(cat "$TMP/kde/issue" "$TMP/kde/motd")
assert_contains "kde: banner tty Ibex" "$out" "Ibex Linux"
assert_contains "kde: motd padrao vira Ibex" "$out" "Welcome to Ibex Linux!"
[ ! -e "$TMP/kde/ibex-nix-profile.sh" ] \
	&& [ ! -e "$TMP/kde/ibex-nix-plasma.sh" ] \
	&& ok "kde: post-install remove env legado ibex-nix.sh" \
	|| not_ok "env legado ibex-nix.sh ficou"

# Idempotente e respeita tema/splash/rc_interactive já
# escolhidos — na raiz GNOME, só com o pacote comum.
root="$TMP/gnome"
printf '[Daemon]\nTheme=breeze\n' > "$root/plymouth/plymouthd.conf"
printf 'rc_verbose=yes\nrc_interactive="YES"\n' > "$root/rc.conf"
IBEX_PLYMOUTH_CONF="$root/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$root/grub" IBEX_RC_CONF="$root/rc.conf" \
	sh "$WALL/ibex-wallpapers.post-install"
out=$(cat "$root/plymouth/plymouthd.conf" "$root/grub" "$root/rc.conf")
assert_contains "gnome: tema manual do usuário preservado" \
	"$out" "Theme=breeze"
assert_not_contains "gnome: splash não duplica" "$out" "splash splash"
assert_contains "gnome: rc_verbose forçado p/ no" "$out" "rc_verbose=no"
assert_contains "gnome: rc_interactive explícito preservado" \
	"$out" 'rc_interactive="YES"'

printf '[Daemon]\nTheme=spinner\n' > "$root/plymouth/plymouthd.conf"
IBEX_PLYMOUTH_CONF="$root/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$root/grub" IBEX_RC_CONF="$root/rc.conf" \
	sh "$WALL/ibex-wallpapers.post-install"
assert_contains "gnome: spinner padrao antigo migra p/ ibex" \
	"$(cat "$root/plymouth/plymouthd.conf")" "Theme=ibex"

# motd do usuário preservado (post-install KDE).
printf 'motd do usuario\n' > "$TMP/kde/motd"
IBEX_ISSUE_FILE="$TMP/kde/issue" IBEX_MOTD_FILE="$TMP/kde/motd" \
	IBEX_LEGACY_PROFILE_ENV="$TMP/kde/ibex-nix-profile.sh" \
	IBEX_LEGACY_PLASMA_ENV="$TMP/kde/ibex-nix-plasma.sh" \
	sh "$PKG/ibex-desktop.post-install"
assert_contains "kde: motd do usuario preservado" \
	"$(cat "$TMP/kde/motd")" "motd do usuario"

# --- Sincronia de pacotes e checksums das fontes ---
if sh "$DISTRO/scripts/check-desktop-sync.sh" > "$TMP/sync.log" 2>&1; then
	ok "kde-plasma.txt sincronizado com ibex-desktop"
else
	not_ok "kde-plasma.txt divergiu do ibex-desktop" "$(cat "$TMP/sync.log")"
fi

for pkgdir in "$PKG" "$WALL"; do
	out=$(cd "$pkgdir" && python3 - <<'PY'
import hashlib, pathlib, re
apk = pathlib.Path('APKBUILD').read_text()
sums = {name: h for h, name in
        re.findall(r'^([0-9a-f]{128})  (\S+)$', apk, re.M)}
# sha512sums usa nomes-base; fontes com subdir (icons/,
# marca/, grub/) idem — busca recursiva pelo nome.
bad = []
for name, expected in sums.items():
    paths = [pathlib.Path(name)] + list(pathlib.Path('.').rglob(name))
    path = next((p for p in paths if p.is_file()), None)
    if path is None or hashlib.sha512(path.read_bytes()).hexdigest() != expected:
        bad.append(name)
print('DIVERGEM: ' + ' '.join(bad) if bad else 'checksums ok')
PY
	)
	assert_contains "sha512sums conferem ($(basename "$pkgdir"))" \
		"$out" "checksums ok"
done


# /etc/zoneinfo de fábrica (Steam via Nix/bwrap, 01/01/2027):
# o pacote comum garante o link e o tzdata nos dois desktops.
if grep -q 'ln -s /usr/share/zoneinfo' "$WALL/APKBUILD" && grep -q 'tzdata' "$WALL/APKBUILD"; then
	ok "zoneinfo garantido pelo ibex-wallpapers (link + tzdata)"
else
	not_ok "zoneinfo ausente no ibex-wallpapers"
fi

echo
echo "$pass passaram, $fail falharam"
[ "$fail" -eq 0 ]

