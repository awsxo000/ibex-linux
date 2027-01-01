#!/bin/sh
set -eu
# Overlay (apkovl) do perfil netiso: boota SÓ o ambiente do
# instalador — sway (compositor Wayland de quiosque) + firefox-esr
# exibindo o Ibex Fix em modo instalador. Sem Plasma, sem SDDM, sem
# live e SEM o repositório offline do sistema: o KDE/GNOME
# é baixado dos repositórios oficiais durante a instalação (rede
# obrigatória; o instalador avisa e bloqueia sem ela).
#
# Além do ambiente de boot, este overlay embute o repositório local
# pequeno em /usr/share/ibex/netiso-repo (pacotes próprios:
# ibex-installer, wallpapers, meta desktop) e as chaves públicas em
# /etc/apk/keys. Quem monta esse diretório é scripts/build-iso.sh
# (PROFILE=netiso), que o deixa em ./netiso-repo ao lado deste
# script (o mkimage roda o genapkovl a partir de aports/scripts) ou
# no caminho de $IBEX_NETISO_REPO. Sem ele, este script FALHA:
# uma netiso sem o repo embutido nasceria quebrada em silêncio.
#
# O restante do desenho (privilégios, quiosque, seatd, rede) é o
# mesmo do perfil installer — ver genapkovl-installer.sh.
#
# Desenho de privilégios (decisão registrada):
# - O Ibex Installer (Ibex Fix em modo instalador) roda como ROOT via OpenRC,
#   porque o modo instalador particiona e instala no disco. Ele
#   escuta só em 127.0.0.1, em porta livre automática (7345-7444),
#   e grava /run/ibex-installer/installer.json com a URL.
# - O navegador e o compositor NÃO rodam como root: o serviço
#   installer-kiosk roda como o usuário "installer" (sem senha,
#   conta travada, sem login — só existe para a sessão gráfica),
#   espera o installer.json e abre o Firefox em quiosque na URL local.
#   Assim, um comprometimento do navegador não é root direto; a
#   superfície privilegiada é só a API local do Ibex Fix.
# - Seat sem elogind: sway/wlroots usa libseat; o daemon seatd
#   (grupo "seat") dá acesso a DRM/input ao usuário installer.
#   Isso evita depender de sessão PAM/elogind num boot sem login.
#   dbus continua (NetworkManager e Firefox usam); elogind NÃO
#   sobe no instalador (o NetworkManager só precisa da biblioteca).
# - Rede: NetworkManager + wpa_supplicant, o mesmo do módulo de
#   rede do Ibex Fix e do sistema instalado — o instalador configura
#   Wi-Fi pela própria interface do Ibex Fix falando com o NM.
# - Resgate: root sem senha no console (Ctrl+Alt+F2), como no live
#   oficial do Alpine. Risco físico conhecido e aceito para mídia
#   de instalação; não há sshd neste perfil.

HOSTNAME="${1:-}"
if [ -z "$HOSTNAME" ]; then
	echo "usage: $0 hostname"
	exit 1
fi

# Netiso contínua (docs/netiso-continua.md): série do bootstrap
# desta mídia (media_series), série validada embutida no build
# (validated_series, fallback sem canal remoto) e canal
# controlado do Ibex (channel_url, vazio enquanto não há
# hospedagem; http só loopback estrito de laboratório, ex.:
# mídia lab 3.23). Valores vêm do config.env via build-iso.sh e
# são validados CEDO, antes de montar overlay: série fora de
# vX.Y canônico, validada atrás da mídia ou mais de 2 séries à
# frente, ou canal inválido falha o build — nunca gera mídia
# que o instalador recusaria (ou aceitaria errado) no boot.
ibex_media_series="${IBEX_MEDIA_SERIES:-v3.25}"
ibex_validated_series="${IBEX_VALIDATED_SERIES:-$ibex_media_series}"
ibex_channel_url="${IBEX_CHANNEL_URL:-}"
# --- Regra do canal/série da netiso (SINCRONIZADA) ---
# Este bloco é idêntico em scripts/check-release-clean.sh e em
# profiles/genapkovl-netiso.sh (o genapkovl roda sozinho dentro
# do aports/scripts, sem poder sourcear a distro) e espelha
# valid_channel_url() do Ibex Fix (backend/src/installer/series.rs).
# Mudou aqui, mude nos três. Canal aceito: vazio (sem
# hospedagem), https://<host>[:porta][/path] ou, só para
# laboratório, http://127.0.0.1[:porta][/path] e
# http://localhost[:porta][/path] — loopback ESTRITO, grafia
# exata. Recusa http público, userinfo (@), host que imita
# loopback (127.0.0.1.exemplo, localhost.exemplo, 127.1,
# 0x7f.0.0.1, [::1]), porta fora de 1-65535 ou com zero à
# esquerda, query/fragmento/% e path com // ou segmento ./...
# Charset fechado porque a URL é interpolada no comando do
# mkimage e gravada no marcador /etc/ibex-netiso.
valid_ibex_channel_url() {
	_vc_url="$1"
	[ -z "$_vc_url" ] && return 0
	case "$_vc_url" in
	*[!A-Za-z0-9.:/_~-]*) return 1 ;;
	esac
	case "$_vc_url" in
	https://*) _vc_scheme="https"; _vc_rest="${_vc_url#https://}" ;;
	http://*) _vc_scheme="http"; _vc_rest="${_vc_url#http://}" ;;
	*) return 1 ;;
	esac
	[ -n "$_vc_rest" ] || return 1
	_vc_authority="${_vc_rest%%/*}"
	case "$_vc_rest" in
	*/*) _vc_path="/${_vc_rest#*/}" ;;
	*) _vc_path="" ;;
	esac
	[ -n "$_vc_authority" ] || return 1
	case "$_vc_authority" in
	*@*) return 1 ;;
	esac
	case "$_vc_authority" in
	*:*)
		_vc_host="${_vc_authority%%:*}"
		_vc_port="${_vc_authority#*:}"
		case "$_vc_port" in
		''|*[!0-9]*|*:*|0?*) return 1 ;;
		esac
		[ "${#_vc_port}" -le 5 ] || return 1
		[ "$_vc_port" -ge 1 ] && [ "$_vc_port" -le 65535 ] || return 1
		;;
	*) _vc_host="$_vc_authority" ;;
	esac
	case "$_vc_path" in
	*//*|*/./*|*/../*|*/.|*/..) return 1 ;;
	esac
	if [ "$_vc_scheme" = "http" ]; then
		case "$_vc_host" in
		127.0.0.1|localhost) return 0 ;;
		*) return 1 ;;
		esac
	fi
	# https: hostname por rótulos ou IPv4 literal estrito.
	# Host que começa imitando loopback é enganoso: recusa.
	case "$_vc_host" in
	''|.*|*.|*..*|-*|*-|*.-*|*-.*|*[!A-Za-z0-9.-]*) return 1 ;;
	127.0.0.1.*|localhost.*) return 1 ;;
	esac
	[ "${#_vc_host}" -le 253 ] || return 1
	case "$_vc_host" in
	*[!0-9.]*) return 0 ;;
	esac
	_vc_rest_host="$_vc_host"
	_vc_octets=0
	while [ -n "$_vc_rest_host" ]; do
		case "$_vc_rest_host" in
		*.*)
			_vc_octet="${_vc_rest_host%%.*}"
			_vc_rest_host="${_vc_rest_host#*.}"
			;;
		*)
			_vc_octet="$_vc_rest_host"
			_vc_rest_host=""
			;;
		esac
		_vc_octets=$((_vc_octets + 1))
		case "$_vc_octet" in
		''|*[!0-9]*|0?*) return 1 ;;
		esac
		[ "${#_vc_octet}" -le 3 ] || return 1
		[ "$_vc_octet" -le 255 ] || return 1
	done
	[ "$_vc_octets" -eq 4 ]
}

# Série estável canônica vX.Y (major >= 3, minor <= 99, sem zero
# à esquerda; nunca latest-stable/edge/patch). Espelha
# Series::parse do Ibex Fix.
valid_ibex_series() {
	case "$1" in
	v[0-9]*.[0-9]*) ;;
	*) return 1 ;;
	esac
	_vs_rest="${1#v}"
	_vs_major="${_vs_rest%%.*}"
	_vs_minor="${_vs_rest#*.}"
	case "$_vs_minor" in
	*.*) return 1 ;;
	esac
	case "$_vs_major" in
	''|*[!0-9]*|0?*) return 1 ;;
	esac
	case "$_vs_minor" in
	''|*[!0-9]*|0?*) return 1 ;;
	esac
	[ "${#_vs_major}" -le 3 ] && [ "${#_vs_minor}" -le 2 ] \
		&& [ "$_vs_major" -ge 3 ]
}

# Posição ordenável da série (só chamar após valid_ibex_series):
# distância = rank(validada) - rank(mídia), como no Ibex Fix.
ibex_series_rank() {
	_sr_rest="${1#v}"
	echo $(( ${_sr_rest%%.*} * 100 + ${_sr_rest#*.} ))
}
# --- fim da regra sincronizada ---

if ! valid_ibex_series "$ibex_media_series"; then
	echo "ERRO: media_series inválida '$ibex_media_series' (esperado vX.Y canônico; nunca latest-stable/edge)" >&2
	exit 1
fi
if ! valid_ibex_series "$ibex_validated_series"; then
	echo "ERRO: validated_series inválida '$ibex_validated_series' (esperado vX.Y canônico; nunca latest-stable/edge)" >&2
	exit 1
fi
_ibex_distance=$(( $(ibex_series_rank "$ibex_validated_series") - $(ibex_series_rank "$ibex_media_series") ))
if [ "$_ibex_distance" -lt 0 ]; then
	echo "ERRO: validated_series $ibex_validated_series é anterior à mídia $ibex_media_series (nunca downgrade mudo)" >&2
	exit 1
fi
if [ "$_ibex_distance" -gt 2 ]; then
	echo "ERRO: validated_series $ibex_validated_series está $_ibex_distance séries à frente da mídia $ibex_media_series (janela máxima: 2)" >&2
	exit 1
fi
if ! valid_ibex_channel_url "$ibex_channel_url"; then
	echo "ERRO: IBEX_CHANNEL_URL inválida '$ibex_channel_url' (esperado vazio, https://<host>[:porta][/path] ou http://127.0.0.1|localhost[:porta][/path] de laboratório; http público/userinfo/host parecido com loopback recusa)" >&2
	exit 1
fi

cleanup() {
	rm -rf "$tmp"
}

makefile() {
	OWNER="$1"
	PERMS="$2"
	FILENAME="$3"
	cat > "$FILENAME"
	chown "$OWNER" "$FILENAME"
	chmod "$PERMS" "$FILENAME"
}

rc_add() {
	mkdir -p "$tmp"/etc/runlevels/"$2"
	ln -sf /etc/init.d/"$1" "$tmp"/etc/runlevels/"$2"/"$1"
}

tmp="$(mktemp -d)"
trap cleanup EXIT

# Diretórios do overlay precisam ser 0755 (ver genapkovl-kde.sh).
umask 022
chmod 755 "$tmp"

mkdir -p "$tmp"/etc
makefile root:root 0644 "$tmp"/etc/hostname <<EOF
$HOSTNAME
EOF

ln -sf /usr/share/zoneinfo/America/Sao_Paulo "$tmp"/etc/localtime

makefile root:root 0644 "$tmp"/etc/motd <<'EOF'

  Ibex Linux — Instalador netiso (acompanha a estável validada do Alpine)
  O sistema é baixado durante a instalação: conecte a rede.
  O instalador gráfico abre sozinho nesta tela.
  Resgate/console: Ctrl+Alt+F2, root sem senha.
  Logs: /var/log/ibex-installer.log e /var/log/installer-kiosk.log

EOF

# Teclado ABNT2 no console como padrão inicial (a escolha na
# interface troca na hora: gráfico via /run/ibex-installer/keyboard vigiado
# pelo quiosque, console via loadkmap do backend). A variável do
# serviço loadkmap é KEYMAP (maiúscula) e o mapa vem direto do
# kbd-bkeymaps — /etc/keymap ninguém cria no live.
mkdir -p "$tmp"/etc/conf.d
makefile root:root 0644 "$tmp"/etc/conf.d/loadkmap <<EOF
KEYMAP="/usr/share/bkeymaps/br/br.bmap.gz"
EOF

mkdir -p "$tmp"/etc/profile.d
makefile root:root 0644 "$tmp"/etc/profile.d/locale.sh <<EOF
export LANG=pt_BR.UTF-8
export LANGUAGE=pt_BR:pt:en
EOF

# QEMU virtio-gpu sem virgl: mesmo contorno do perfil kde (forçar
# kms_swrast/llvmpipe nesse hardware; GPUs reais não são afetadas).
# O lançador do quiosque lê este arquivo antes de subir o compositor.
makefile root:root 0644 "$tmp"/etc/profile.d/virtio-gpu-swrast.sh <<'EOF'
for d in /sys/class/drm/card*/device; do
	v=$(cat "$d/vendor" 2>/dev/null)
	dev=$(cat "$d/device" 2>/dev/null)
	if [ "$v" = "0x1af4" ] && [ "$dev" = "0x1050" ]; then
		export LIBGL_ALWAYS_SOFTWARE=1
		export MESA_LOADER_DRIVER_OVERRIDE=kms_swrast
		break
	fi
done
EOF

# Rede pelo NetworkManager (Wi-Fi configurado na tela do Ibex Fix)
mkdir -p "$tmp"/etc/network
makefile root:root 0644 "$tmp"/etc/network/interfaces <<EOF
auto lo
iface lo inet loopback
EOF

mkdir -p "$tmp"/etc/NetworkManager
makefile root:root 0644 "$tmp"/etc/NetworkManager/NetworkManager.conf <<EOF
[main]
dhcp=internal
plugins=ifupdown,keyfile

[ifupdown]
managed=true
EOF

# --- Serviços próprios do instalador ---

mkdir -p "$tmp"/etc/init.d "$tmp"/usr/local/bin

# Cria o usuário do quiosque antes da sessão gráfica.
makefile root:root 0755 "$tmp"/etc/init.d/usuario-installer <<'EOF'
#!/sbin/openrc-run

description="Cria o usuário installer (sessão do quiosque)"

depend() {
	need localmount
	before installer-kiosk
}

start() {
	ebegin "Criando usuário installer"
	if ! id installer >/dev/null 2>&1; then
		adduser -D -g "Instalador" installer
		# seat: acesso ao seatd; video/input: DRM e libinput
		for g in seat video input audio; do
			addgroup installer "$g" 2>/dev/null || true
		done
		# Conta travada: sem senha e sem login (a sessão é
		# iniciada pelo OpenRC como este usuário).
		sed -i 's/^installer:[^:]*:/installer:!:/' /etc/shadow
	fi
	# HOME do quiosque: o adduser -D não cria o diretório no live e
	# o Firefox morre com "profile cannot be loaded" (VM 22/12/2026).
	mkdir -p /home/installer
	chown installer:installer /home/installer
	chmod 755 /home/installer
	# XDG_RUNTIME_DIR manual: sem elogind não há quem crie
	# /run/user/<uid>; sway e Firefox precisam dele.
	uid=$(id -u installer)
	mkdir -p "/run/user/$uid"
	chown installer:installer "/run/user/$uid"
	chmod 700 "/run/user/$uid"
	eend 0
}
EOF

# Ibex Fix em modo instalador, como root, só em 127.0.0.1.
# A porta é automática (7345-7444): NÃO fixe IBEX_INSTALLER_PORT aqui; o
# lançador do quiosque lê a URL de /run/ibex-installer/installer.json.
makefile root:root 0755 "$tmp"/etc/init.d/ibex-installer <<'EOF'
#!/sbin/openrc-run

description="Ibex Installer (Ibex Fix em modo instalador (root, 127.0.0.1)"

command="/usr/bin/ibex-installer"
command_args="serve --host 127.0.0.1 --port auto
	--runtime-dir /run/ibex-installer
	--modules-dir /usr/share/ibex-installer/modules
	--static-dir /usr/share/ibex-installer/frontend"
# supervise-daemon reinicia o instalador se ele cair (tela preta
# sem saída é o pior caso numa mídia de instalação); com ele,
# command_background não é usado — quem backgrounda é o supervisor.
supervisor="supervise-daemon"
respawn_delay=2
respawn_max=10
respawn_period=60
pidfile="/run/ibex-installer.pid"
output_log="/var/log/ibex-installer.log"
error_log="/var/log/ibex-installer.log"

depend() {
	need localmount dbus
	after networkmanager udev-settle
}

start_pre() {
	mkdir -p /run/ibex-installer
	export IBEX_INSTALLER_INSTALLER=1
	# Netiso: o backend expõe isto no status (rede obrigatória,
	# ambientes disponíveis) e a UI bloqueia sem rede.
	export IBEX_INSTALLER_NETISO=1
	export IBEX_INSTALLER_HOST=127.0.0.1
	export IBEX_INSTALLER_PORT=auto
	export IBEX_INSTALLER_RUNTIME_DIR=/run/ibex-installer
	export IBEX_INSTALLER_MODULES_DIR=/usr/share/ibex-installer/modules
	export IBEX_INSTALLER_NO_OPEN=1
	export LANG=pt_BR.UTF-8
}
EOF

# Contrato Nix da mídia (Fase 0A, config.env da distro): fonte
# única runtime de "Nix disponível nesta mídia". SEMPRE grava
# /etc/conf.d/ibex-installer (mesmo nome do serviço OpenRC
# ibex-installer, que o openrc-run lê e exporta ao backend):
# IBEX_ENABLE_NIX (0/1) + IBEX_NIX_INSTALLER_SHA256 (vazio ou
# 64 hex auditado). Disponível = IBEX_ENABLE_NIX=1 E hash válido;
# qualquer outro caso o backend expõe nix_available=false e a
# interface marca o Nix indisponível nesta mídia (sem prometer
# ativação posterior). Nix habilitado sem hash válido = falha
# aqui também, nunca ISO com Nix quebrado em silêncio. Hash de
# script público não é segredo: arquivo 0644 root:root.
case "${IBEX_ENABLE_NIX:-0}" in
0|1) ;;
*)
	echo "ERRO: IBEX_ENABLE_NIX inválido (esperado 0 ou 1)" >&2
	exit 1 ;;
esac
case "${IBEX_NIX_INSTALLER_SHA256:-}" in
"") ;;
*[!0-9a-fA-F]*)
	echo "ERRO: IBEX_NIX_INSTALLER_SHA256 inválido (esperado 64 hex)" >&2
	exit 1 ;;
*)
	if [ "${#IBEX_NIX_INSTALLER_SHA256}" -ne 64 ]; then
		echo "ERRO: IBEX_NIX_INSTALLER_SHA256 inválido (esperado 64 hex)" >&2
		exit 1
	fi
	;;
esac
if [ "${IBEX_ENABLE_NIX:-0}" = "1" ] && [ -z "${IBEX_NIX_INSTALLER_SHA256:-}" ]; then
	echo "ERRO: IBEX_ENABLE_NIX=1 sem IBEX_NIX_INSTALLER_SHA256 (config.env)" >&2
	exit 1
fi
mkdir -p "$tmp"/etc/conf.d
# Valores já validados acima (0/1 e vazio/64 hex): seguros para
# interpolar no arquivo que o OpenRC vai sourcear.
makefile root:root 0644 "$tmp"/etc/conf.d/ibex-installer <<EOF
# Gerenciado pelo Ibex Linux — contrato Nix desta mídia.
# Disponível somente com IBEX_ENABLE_NIX=1 e hash válido (64 hex).
export IBEX_ENABLE_NIX=${IBEX_ENABLE_NIX:-0}
export IBEX_NIX_INSTALLER_SHA256=${IBEX_NIX_INSTALLER_SHA256:-}
EOF

# Lançador do quiosque: espera o Ibex Fix publicar a URL e abre
# sway + Firefox nela. Roda como o usuário installer.
makefile root:root 0755 "$tmp"/usr/local/bin/installer-kiosk <<'EOF'
#!/bin/sh
# Espera /run/ibex-installer/installer.json (contrato do backend: campo "url")
# e sobe o quiosque: sway (compositor Wayland) + Firefox em tela
# cheia. Trocar o teclado do instalador NÃO reinicia a sessão: o
# backend grava a escolha em /run/ibex-installer/keyboard (POST
# /api/installer/keyboard) e este lançador aplica o novo layout no
# compositor vivo via IPC do sway (swaymsg input ... xkb_layout),
# sem expor TTY/logs e sem tela preta — o cage anterior só lia
# XKB_DEFAULT_* na subida e obrigava relançar cage+Firefox,
# expondo o console por ~17s em hardware real (vídeo do Wilson,
# 27/12/2026). Se sway/Firefox cair, tenta de novo — numa mídia
# de instalação, tela preta sem saída é o pior caso.
set -u

export HOME=/home/installer
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export LANG=pt_BR.UTF-8
export LANGUAGE=pt_BR:pt:en
keyboard_file=/run/ibex-installer/keyboard
layout=br
variant=abnt2
read_keyboard() {
	layout=br
	variant=abnt2
	if [ -f "$keyboard_file" ]; then
		l=$(sed -n 's/^layout=//p' "$keyboard_file" | head -n 1)
		v=$(sed -n 's/^variant=//p' "$keyboard_file" | head -n 1)
		case "$l" in
		'' | *[!a-z0-9_-]*) ;;
		*)
			layout=$l
			variant=$v
			;;
		esac
		case "$variant" in
		*[!a-z0-9_-]*) variant="" ;;
		esac
	fi
}
read_url() {
	sed -n 's/.*"url": *"\([^"]*\)".*/\1/p' /run/ibex-installer/installer.json 2>/dev/null | head -n 1
}
export MOZ_ENABLE_WAYLAND=1
# Sem GPU utilizável, o Firefox em software ainda funciona.
export MOZ_WEBRENDER=0

# Contorno virtio-gpu/QEMU (ver /etc/profile.d no apkovl)
[ -f /etc/profile.d/virtio-gpu-swrast.sh ] && \
	. /etc/profile.d/virtio-gpu-swrast.sh

mkdir -p "$HOME/.config" "$HOME/.mozilla-installer" "$XDG_RUNTIME_DIR"

# Quiosque limpo: sem barra de telemetria, sync ou boas-vindas do
# Firefox por cima do instalador (visto em VM em 22/12/2026).
if [ ! -f "$HOME/.mozilla-installer/user.js" ]; then
	cat >"$HOME/.mozilla-installer/user.js" <<'PREFS'
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
user_pref("toolkit.telemetry.enabled", false);
user_pref("toolkit.telemetry.unified", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("identity.fxaccounts.enabled", false);
user_pref("browser.uitour.enabled", false);
PREFS
fi

url=""
i=0
while [ "$i" -lt 120 ]; do
	url=$(read_url)
	[ -n "$url" ] && break
	i=$((i + 1))
	sleep 1
done

if [ -z "$url" ]; then
	echo "installer-kiosk: Ibex Installer não publicou /run/ibex-installer/installer.json" >&2
	echo "veja /var/log/ibex-installer.log (Ctrl+Alt+F2)" >&2
	exit 1
fi

# URL do quiosque com identidade do instalador desde o primeiro
# paint (splash Ibex, não Ibex Fix — ver frontend/index.html).
kiosk_url() {
	case "$1" in
	*\?*) printf '%s&installer=1' "$1" ;;
	*) printf '%s?installer=1' "$1" ;;
	esac
}

sway_sock() {
	# shellcheck disable=SC2086
	set -- "$XDG_RUNTIME_DIR"/sway-ipc.*.sock
	[ -S "$1" ] && printf '%s' "$1"
}

# Aplica o layout vigente no compositor vivo. Retorna !=0 se o
# IPC não responder (quem chama decide o último recurso).
apply_keyboard() {
	read_keyboard
	sock=$(sway_sock)
	[ -n "$sock" ] || return 1
	t0=$(date +%s)
	# Uma chamada por comando: o swaymsg junta os argumentos com
	# espaço e o sway leria tudo como um comando só (falha real
	# na rc2, 27/12/2026). Sequência em três passos para o par
	# layout/variante nunca ficar inválido no meio: limpa a
	# variante (válida em qualquer layout), troca o layout e só
	# então aplica a variante nova (rc3 provou que variante nova
	# sobre layout antigo é recusada pelo sway).
	SWAYSOCK="$sock" swaymsg \
		'input type:keyboard xkb_variant ""' || return 1
	SWAYSOCK="$sock" swaymsg \
		"input type:keyboard xkb_layout $layout" || return 1
	if [ -n "$variant" ]; then
		SWAYSOCK="$sock" swaymsg \
			"input type:keyboard xkb_variant $variant" || return 1
	fi
	echo "installer-kiosk: teclado aplicado no lugar: $layout${variant:+/$variant} em $(( $(date +%s) - t0 ))s (sem reiniciar a sessão)"
}

launch_firefox() {
	sock=$(sway_sock)
	[ -n "$sock" ] || return 1
	SWAYSOCK="$sock" swaymsg -q \
		"exec firefox-esr --kiosk --no-remote --profile $HOME/.mozilla-installer '$(kiosk_url "$url")'"
}

# Console limpo antes da primeira subida: o VT não mostra o log
# de boot se o compositor demorar ou cair.
printf '\033[2J\033[H' >/dev/tty1 2>/dev/null || true

while true; do
	read_keyboard
	url_now=$(read_url)
	[ -n "$url_now" ] && url=$url_now
	sway_config="$XDG_RUNTIME_DIR/ibex-kiosk-sway.conf"
	{
		echo "output * bg #0d4f4a solid_color"
		echo "input type:keyboard {"
		echo "    xkb_layout $layout"
		[ -n "$variant" ] && echo "    xkb_variant $variant"
		echo "}"
		echo "default_border none"
		echo "default_floating_border none"
		echo "gaps inner 0"
		echo "gaps outer 0"
		echo "focus_follows_mouse no"
		echo "mouse_warping none"
		echo "xwayland disable"
		echo 'for_window [app_id="firefox"] fullscreen enable'
		echo 'for_window [class="Firefox"] fullscreen enable'
		echo "exec firefox-esr --kiosk --no-remote --profile $HOME/.mozilla-installer '$(kiosk_url "$url")'"
	} >"$sway_config"
	echo "installer-kiosk: abrindo $url (teclado $layout${variant:+/$variant})"
	sway -c "$sway_config" &
	sway_pid=$!
	keyboard_seen=$(cat "$keyboard_file" 2>/dev/null)
	apply_fails=0
	while kill -0 "$sway_pid" 2>/dev/null; do
		sleep 0.2
		keyboard_now=$(cat "$keyboard_file" 2>/dev/null)
		if [ -n "$keyboard_now" ] && [ "$keyboard_now" != "$keyboard_seen" ]; then
			keyboard_seen=$keyboard_now
			if apply_keyboard; then
				apply_fails=0
			else
				apply_fails=$((apply_fails + 1))
				echo "installer-kiosk: swaymsg falhou ($apply_fails/3) ao aplicar teclado" >&2
				if [ "$apply_fails" -ge 3 ]; then
					echo "installer-kiosk: último recurso: reiniciando o quiosque" >&2
					kill "$sway_pid" 2>/dev/null
					break
				fi
				# Tenta de novo na próxima volta sem perder a troca.
				keyboard_seen=""
				sleep 1
			fi
		fi
		url_now=$(read_url)
		if [ -n "$url_now" ] && [ "$url_now" != "$url" ]; then
			# Backend reiniciou com outra porta: relança só o
			# Firefox dentro do mesmo compositor (fundo sólido
			# cobre a troca; nada de TTY).
			echo "installer-kiosk: backend reiniciou (nova URL $url_now); relançando só o Firefox"
			url=$url_now
			killall firefox-esr 2>/dev/null || true
			sleep 1
			launch_firefox || true
		fi
		if ! pgrep -x firefox-esr >/dev/null 2>&1; then
			# Firefox caiu: relança dentro do compositor vivo.
			sleep 1
			if kill -0 "$sway_pid" 2>/dev/null && \
				! pgrep -x firefox-esr >/dev/null 2>&1; then
				echo "installer-kiosk: Firefox caiu; relançando no compositor vivo" >&2
				launch_firefox || true
				sleep 2
			fi
		fi
	done
	wait "$sway_pid" 2>/dev/null
	killall firefox-esr 2>/dev/null || true
	printf '\033[2J\033[H' >/dev/tty1 2>/dev/null || true
	echo "installer-kiosk: sway encerrou; reiniciando em 2s" >&2
	sleep 2
done
EOF

makefile root:root 0755 "$tmp"/etc/init.d/installer-kiosk <<'EOF'
#!/sbin/openrc-run

description="Quiosque do instalador (sway + Firefox, usuário installer)"

command="/usr/local/bin/installer-kiosk"
command_user="installer:installer"
command_background="yes"
pidfile="/run/installer-kiosk.pid"
output_log="/var/log/installer-kiosk.log"
error_log="/var/log/installer-kiosk.log"

depend() {
	need localmount dbus seatd usuario-installer ibex-installer
	after networkmanager udev-settle
}

start_pre() {
	# O start-stop-daemon abre o log já como o usuário installer e
	# /var/log é do root: sem pré-criar com o dono certo, o serviço
	# morre com "unable to redirect the logfile ... Permission
	# denied" (visto no boot em VM em 22/12/2026).
	touch /var/log/installer-kiosk.log
	chown installer:installer /var/log/installer-kiosk.log
}
EOF

# Pacotes instalados no boot do instalador — SÓ o ambiente do
# instalador. Precisam estar também em "apks" (mkimg.netiso.sh ou
# mkimg.custom.sh). Espelho documentado em packages/netiso.txt.
# Estimativa: ~1,1 GiB instalados (índice v3.25).
mkdir -p "$tmp"/etc/apk
makefile root:root 0644 "$tmp"/etc/apk/world <<EOF
alpine-base
ibex-installer
bash
coreutils
util-linux
util-linux-misc
sfdisk
lsblk
findmnt
blkid
parted
sgdisk
e2fsprogs
e2fsprogs-extra
dosfstools
xfsprogs
btrfs-progs
f2fs-tools
grub
grub-bios
grub-efi
efibootmgr
syslinux
curl
ca-certificates
alpine-keys
tzdata
chrony
doas
lang
musl-locales
eudev
eudev-openrc
dbus
dbus-openrc
seatd
seatd-openrc
sway
xkeyboard-config
kbd-bkeymaps
mesa-dri-gallium
firefox-esr
font-noto
font-noto-cjk
font-noto-arabic
font-noto-devanagari
font-noto-bengali
font-noto-tamil
font-noto-telugu
font-noto-thai
font-noto-hebrew
font-noto-ethiopic
font-noto-georgian
font-noto-armenian
networkmanager
networkmanager-openrc
networkmanager-wifi
networkmanager-cli
cryptsetup
wpa_supplicant
wpa_supplicant-openrc
linux-firmware-intel
linux-firmware-brcm
linux-firmware-ath10k
linux-firmware-ath11k
linux-firmware-ath12k
linux-firmware-rtw88
linux-firmware-rtw89
linux-firmware-mediatek
linux-firmware-qca
linux-firmware-rtlwifi
linux-firmware-realtek
linux-firmware-amdgpu
linux-firmware-rtl_nic
EOF

rc_add devfs sysinit
rc_add dmesg sysinit
rc_add udev sysinit
rc_add udev-trigger sysinit
rc_add udev-settle sysinit
rc_add hwdrivers sysinit
rc_add modloop sysinit

rc_add hwclock boot
rc_add modules boot
rc_add sysctl boot
rc_add hostname boot
rc_add bootmisc boot
rc_add syslog boot
rc_add loadkmap boot

rc_add udev-postmount default
rc_add dbus default
rc_add seatd default
rc_add networkmanager default
rc_add chronyd default
rc_add usuario-installer default
rc_add ibex-installer default
rc_add installer-kiosk default

rc_add mount-ro shutdown
rc_add killprocs shutdown
rc_add savecache shutdown

# --- Repositório local embutido (netiso) ---
# Montado por scripts/build-iso.sh: x86_64/ e noarch/ com os .apk
# próprios e o APKINDEX assinado, e keys/
# com as chaves públicas (builder).
netiso_repo=""
for candidate in "${IBEX_NETISO_REPO:-}" \
		"$(dirname "$0")/netiso-repo" "./netiso-repo"; do
	if [ -n "$candidate" ] && [ -d "$candidate/x86_64" ]; then
		netiso_repo="$candidate"
		break
	fi
done
if [ -z "$netiso_repo" ]; then
	echo "ERRO: repositório local da netiso não encontrado" >&2
	echo "(esperado em \$IBEX_NETISO_REPO ou ./netiso-repo)." >&2
	echo "Builde com: make netiso-iso (scripts/build-iso.sh monta" >&2
	echo "o repo a partir de repo/)." >&2
	exit 1
fi
mkdir -p "$tmp"/usr/share/ibex/netiso-repo "$tmp"/etc/apk/keys
cp -R "$netiso_repo"/x86_64 "$tmp"/usr/share/ibex/netiso-repo/
if [ -d "$netiso_repo/noarch" ]; then
	cp -R "$netiso_repo"/noarch "$tmp"/usr/share/ibex/netiso-repo/
fi
for key in "$netiso_repo"/keys/*.pub; do
	[ -f "$key" ] || continue
	cp "$key" "$tmp"/etc/apk/keys/
done
# O backend lê este marcador para saber que é netiso e onde está o
# repositório local embutido (além de IBEX_INSTALLER_NETISO=1 no serviço).
# Os campos de série/canal foram validados no início deste
# script (regra sincronizada com check-release-clean.sh e com
# valid_channel_url do Ibex Fix).
makefile root:root 0644 "$tmp"/etc/ibex-netiso <<EOF
netiso=1
local_repo=/usr/share/ibex/netiso-repo
media_series=$ibex_media_series
validated_series=$ibex_validated_series
channel_url=$ibex_channel_url
EOF

# Garante 0755 em todos os diretórios do overlay (ver genapkovl-kde.sh)
find "$tmp" -type d -exec chmod 755 {} +

# mtime fixo antigo: VM com RTC local nao gera clock skew do OpenRC
find "$tmp" -exec touch -h -d @1577836800 {} +
tar --sort=name -c -C "$tmp" etc usr | gzip -9n > "$HOSTNAME.apkovl.tar.gz"
