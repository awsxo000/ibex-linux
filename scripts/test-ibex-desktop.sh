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
	"$apkbuild" 'replaces="discover-backend-apk breeze-icons plasma-workspace"'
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

# --- Discover: AppStream da série + Escolha do editor ---
# A Home lê a lista JSON (featuredurlrc), não kudo; o XML em
# swcatalog dá id+pkgname locais a cada app da lista, para a
# primeira abertura (sem cache do catálogo externo) não
# deduplicar tudo num item só. IDs exatos do catálogo
# Alpine v3.25 community; kate sem .desktop (exigência do
# backend APK) e systemsettings fora daquele catálogo.
out=$(python3 - "$PKG/ibex-appstream-data.json" \
	"$PKG/ibex-featured.xml" "$PKG/ibex-discover-featured.json" <<'PY'
import json, sys
import xml.etree.ElementTree as ET
print('\n'.join(json.load(open(sys.argv[1]))['urls']))
root = ET.parse(sys.argv[2]).getroot()
xml_pkgs = []
for comp in root.iter('component'):
    xml_pkgs.append(comp.findtext('pkgname'))
    print(comp.get('merge'), comp.get('priority'),
          comp.findtext('id'), comp.findtext('pkgname'),
          bool(comp.findtext('name')), bool(comp.findtext('summary')),
          comp.findtext('icon'))
featured = json.load(open(sys.argv[3]))
print('featured:', ' '.join(featured))
print('sincronia:', [u.removeprefix('apk://') for u in featured] == xml_pkgs)
print('ids unicos:', len({c.findtext('id') for c in root.iter('component')})
      == len(xml_pkgs))
PY
)
assert_contains "AppStream v3.25 main" "$out" "data/v3.25/main/"
assert_contains "AppStream v3.25 community" "$out" "data/v3.25/community/"
assert_not_contains "AppStream sem edge/testing" "$out" "edge"
assert_contains "componente local firefox-esr (id exato)" "$out" \
	"None None org.mozilla.firefox-esr firefox-esr True True"
assert_contains "componente local dolphin (id com .desktop)" "$out" \
	"None None org.kde.dolphin.desktop dolphin True True"
assert_contains "componente local kate (id sem .desktop)" "$out" \
	"None None org.kde.kate kate True True"
assert_not_contains "sem merge append (descartado sem base)" "$out" "append"
assert_contains "lista Featured em apk://<pacote>" "$out" \
	"featured: apk://firefox-esr apk://dolphin apk://kate"
assert_contains "lista Featured sincronizada com o XML" "$out" \
	"sincronia: True"
assert_contains "ids de componente únicos" "$out" "ids unicos: True"
# Ícone stock = Icon= do .desktop upstream, não o nome do
# pacote: konsole/kinfocenter não existem no Breeze e a grade
# Featured mostrava ícone genérico (ISO bateria, 28/12/2026).
assert_contains "ícone Konsole é utilities-terminal" "$out" \
	"org.kde.konsole.desktop konsole True True utilities-terminal"
assert_contains "ícone Info Center é hwinfo" "$out" \
	"org.kde.kinfocenter kinfocenter True True hwinfo"
apkbuild=$(cat "$PKG/APKBUILD")
# O downloader soma todos os *.json do diretório: o JSON do
# Ibex tem de sobrescrever o do Alpine no mesmo caminho (via
# replaces), senão baixa v3.25 E edge+testing (5 catálogos).
assert_contains "JSON AppStream sobrescreve o do Alpine" "$apkbuild" \
	'/usr/share/libdiscover/external-appstream-urls/alpine-appstream-data.json'
assert_not_contains "sem segundo JSON ao lado do do Alpine" "$apkbuild" \
	"external-appstream-urls/ibex-appstream-data.json"
assert_contains "replaces p/ sobrescrever arquivo do backend" \
	"$apkbuild" 'replaces="discover-backend-apk breeze-icons plasma-workspace"'
assert_contains "featuredurlrc aponta para a lista local" "$apkbuild" \
	"FeaturedListingURL=file:///usr/share/ibex/discover-featured.json"
assert_contains "XML instalado em swcatalog" "$apkbuild" \
	'/usr/share/swcatalog/xml/ibex-featured.xml'
assert_not_contains "XML fora do app-info legado" "$apkbuild" \
	"/usr/share/app-info/xmls/ibex-featured.xml"

# --- Plymouth: post-install define spinner e splash ---
# IBEX_ISSUE_FILE/IBEX_RC_CONF sempre no TMP: sem eles o
# post-install escreveria no /etc real de quem roda o teste.
mkdir -p "$TMP/plymouth"
printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet loglevel=3"\n' > "$TMP/grub"
printf '#rc_verbose=no\n#rc_interactive="YES"\n' > "$TMP/rc.conf"
printf 'Welcome to Alpine!\n' > "$TMP/motd"
IBEX_PLYMOUTH_CONF="$TMP/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$TMP/grub" \
	IBEX_ISSUE_FILE="$TMP/issue" \
	IBEX_RC_CONF="$TMP/rc.conf" IBEX_MOTD_FILE="$TMP/motd" \
	sh "$PKG/ibex-desktop.post-install"
out=$(cat "$TMP/plymouth/plymouthd.conf" "$TMP/grub" \
	"$TMP/issue" "$TMP/rc.conf" "$TMP/motd")
assert_contains "plymouthd.conf com Theme=spinner" "$out" "Theme=spinner"
assert_contains "GRUB ganha splash" "$out" 'loglevel=3 splash"'
assert_contains "banner tty Ibex" "$out" "Ibex Linux"
assert_contains "motd padrao vira Ibex" "$out" "Welcome to Ibex Linux!"
assert_contains "rc_verbose=no ativo" "$out" "rc_verbose=no"
assert_contains "rc_interactive desligado p/ o plugin" "$out" \
	'rc_interactive="NO"'
assert_not_contains "sem EINFO_QUIET global (Esc/erro ficam)" \
	"$out" "EINFO_QUIET"

# Idempotente e respeita tema/splash/rc_interactive já escolhidos.
printf '[Daemon]\nTheme=breeze\n' > "$TMP/plymouth/plymouthd.conf"
printf 'rc_verbose=yes\nrc_interactive="YES"\n' > "$TMP/rc.conf"
printf 'motd do usuario\n' > "$TMP/motd"
IBEX_PLYMOUTH_CONF="$TMP/plymouth/plymouthd.conf" \
	IBEX_GRUB_DEFAULT="$TMP/grub" \
	IBEX_ISSUE_FILE="$TMP/issue" \
	IBEX_RC_CONF="$TMP/rc.conf" IBEX_MOTD_FILE="$TMP/motd" \
	sh "$PKG/ibex-desktop.post-install"
out=$(cat "$TMP/plymouth/plymouthd.conf" "$TMP/grub" "$TMP/rc.conf" "$TMP/motd")
assert_contains "tema manual do usuário preservado" "$out" "Theme=breeze"
assert_not_contains "splash não duplica" "$out" "splash splash"
assert_contains "rc_verbose forçado p/ no" "$out" "rc_verbose=no"
assert_contains "rc_interactive explícito preservado" "$out" \
	'rc_interactive="YES"'
assert_contains "motd do usuario preservado" "$out" "motd do usuario"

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
