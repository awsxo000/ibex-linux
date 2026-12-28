#!/bin/sh
# Testes locais das correções do ibex-desktop (28/12/2026):
# Kickoff seguindo o tema, prompt do bash, fastfetch sem
# "(base Alpine...)", Discover (AppStream da série + Featured)
# e Plymouth spinner no post-install. Sem VM: Plasma/dbus-send e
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

# --- Kickoff: variante pela cor de fundo / nome do esquema ---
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

kickoff_once() { # kdeglobals-conteúdo -> log do stub
	printf '%s\n' "$1" > "$TMP/home/.config/kdeglobals"
	: > "$TMP/stub.log"
	HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" \
		STUB_LOG="$TMP/stub.log" \
		sh "$PKG/ibex-kickoff-icon" --once
	echo "rc=$?"
	cat "$TMP/stub.log"
}

out=$(kickoff_once '[General]
ColorScheme=Breeze
[Colors:Window]
BackgroundNormal=239,240,241')
assert_contains "tema claro -> botão escuro" "$out" "ibex-menu-dark"
assert_contains "aplica via Plasma (evaluateScript)" "$out" \
	"org.kde.PlasmaShell.evaluateScript"

out=$(kickoff_once '[General]
ColorScheme=BreezeDark
[Colors:Window]
BackgroundNormal=42,46,50')
assert_contains "tema escuro -> botão claro" "$out" "ibex-menu-light"

out=$(kickoff_once '[General]
ColorScheme=MeuTemaEscuro')
assert_contains "esquema *Dark* sem cores -> botão claro" "$out" \
	"ibex-menu-light"

out=$(kickoff_once '[General]
ColorScheme=Breeze')
assert_contains "Breeze sem cores -> botão escuro" "$out" "ibex-menu-dark"

out=$(printf '' > "$TMP/home/.config/kdeglobals"
	: > "$TMP/stub.log"
	HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" \
		STUB_LOG="$TMP/stub.log" sh "$PKG/ibex-kickoff-icon" --once
	cat "$TMP/stub.log")
assert_contains "sem kdeglobals (1º login) -> botão escuro" "$out" \
	"ibex-menu-dark"

# Ícone manual: Plasma responde "manual", script sai com 2
# e não cai para edição de arquivo.
out=$(printf '[General]\nColorScheme=Breeze\n' \
		> "$TMP/home/.config/kdeglobals"
	: > "$TMP/stub.log"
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
printf '[General]\nColorScheme=Breeze\n' > "$TMP/home/.config/kdeglobals"
: > "$TMP/stub.log"
HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" STUB_LOG="$TMP/stub.log" \
	sh "$PKG/ibex-kickoff-icon" --once
out=$(cat "$TMP/stub.log")
assert_contains "fallback sem Plasma corrige o arquivo" "$out" \
	"--key icon ibex-menu-dark"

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
out=$(python3 - "$PKG/fastfetch-config.jsonc" <<'PY'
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
logo=$(cat "$PKG/fastfetch-logo.txt")
assert_not_contains "logo fastfetch sem texto abaixo" "$logo" "Linux"

# --- Discover: AppStream da série + Featured bem-formados ---
out=$(python3 - "$PKG/ibex-appstream-data.json" "$PKG/ibex-featured.xml" <<'PY'
import json, sys
import xml.etree.ElementTree as ET
urls = json.load(open(sys.argv[1]))['urls']
print('\n'.join(urls))
root = ET.parse(sys.argv[2]).getroot()
for comp in root.iter('component'):
    kudos = [k.text for k in comp.iter('kudo')]
    print(comp.get('merge'), comp.findtext('id'), comp.findtext('pkgname'), kudos)
PY
)
assert_contains "AppStream v3.25 main" "$out" "data/v3.25/main/"
assert_contains "AppStream v3.25 community" "$out" "data/v3.25/community/"
assert_not_contains "AppStream sem edge/testing" "$out" "edge"
assert_contains "Featured firefox-esr" "$out" \
	"append org.mozilla.firefox-esr firefox-esr ['Featured']"
assert_contains "Featured dolphin" "$out" \
	"append org.kde.dolphin dolphin ['Featured']"

# --- Plymouth: post-install define spinner e splash ---
mkdir -p "$TMP/plymouth"
printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet loglevel=3"\n' > "$TMP/grub"
IBEX_PLYMOUTH_CONF="$TMP/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$TMP/grub" \
	sh "$PKG/ibex-desktop.post-install"
out=$(cat "$TMP/plymouth/plymouthd.conf" "$TMP/grub")
assert_contains "plymouthd.conf com Theme=spinner" "$out" "Theme=spinner"
assert_contains "GRUB ganha splash" "$out" 'loglevel=3 splash"'

# Idempotente e respeita tema/splash já escolhidos.
printf '[Daemon]\nTheme=breeze\n' > "$TMP/plymouth/plymouthd.conf"
IBEX_PLYMOUTH_CONF="$TMP/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$TMP/grub" \
	sh "$PKG/ibex-desktop.post-install"
out=$(cat "$TMP/plymouth/plymouthd.conf" "$TMP/grub")
assert_contains "tema manual do usuário preservado" "$out" "Theme=breeze"
assert_not_contains "splash não duplica" "$out" "splash splash"

# --- Sincronia de pacotes e checksums das fontes ---
if sh "$DISTRO/scripts/check-desktop-sync.sh" > "$TMP/sync.log" 2>&1; then
	ok "kde-plasma.txt sincronizado com ibex-desktop"
else
	not_ok "kde-plasma.txt divergiu do ibex-desktop" "$(cat "$TMP/sync.log")"
fi

out=$(cd "$PKG" && python3 - <<'PY'
import hashlib, pathlib, re
apk = pathlib.Path('APKBUILD').read_text()
sums = {name: h for h, name in
        re.findall(r'^([0-9a-f]{128})  (\S+)$', apk, re.M)}
# sha512sums usa nomes-base; fontes com subdir (icons/) idem.
bad = []
for name, expected in sums.items():
    paths = [pathlib.Path(name)] + list(pathlib.Path('icons').glob(name))
    path = next((p for p in paths if p.exists()), None)
    if path is None or hashlib.sha512(path.read_bytes()).hexdigest() != expected:
        bad.append(name)
print('DIVERGEM: ' + ' '.join(bad) if bad else 'checksums ok')
PY
)
assert_contains "sha512sums conferem com as fontes" "$out" "checksums ok"

echo
echo "$pass passaram, $fail falharam"
[ "$fail" -eq 0 ]
