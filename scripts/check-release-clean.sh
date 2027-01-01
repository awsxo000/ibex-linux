#!/bin/sh
# Checagem de higiene/contrato de release (Fase 0, 25/12/2026).
# Rejeita artefatos gerados nas árvores que vão para o pacote/ISO,
# verifica docs/MODULOS.md no checkout do Ibex Fix e valida o contrato
# do hash do instalador do Nix. Não altera nada; só lê e falha.
#
# Uso: IBEX_INSTALLER_SRC=/caminho/do/ibex-installer sh scripts/check-release-clean.sh
# Sem IBEX_INSTALLER_SRC acessível, confere só a distro e avisa (auditoria
# isolada permissiva); IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 exige o checkout.
# Gerar ISO installer/netiso exige IBEX_INSTALLER_SRC sempre (Makefile
# require-installer-src + build-iso.sh), mesmo sem a variável.
set -eu

cd "$(dirname "$0")/.."
# config.env define os defaults oficiais (ambiente sobrescreve:
# série/pin com expansão sem ':', para vazio explícito não cair
# no default em silêncio). A fonte versionada é config.env.
. ./config.env

fail=0
err() { echo "ERRO: $*" >&2; fail=1; }

# 1. Artefatos gerados fora das pastas de build (out/work/repo/
#    aports/build e os *-lab323 são saída local, fora do pacote).
scan_tree() {
	_label="$1"; _root="$2"
	_found="$(find "$_root" \
		\( -path "$_root/out" -o -path "$_root/work" \
		   -o -path "$_root/repo" -o -path "$_root/aports" \
		   -o -path "$_root/out-lab323" -o -path "$_root/work-lab323" \
		   -o -path "$_root/aports-lab323" \
		   -o -path "$_root/build" \) -prune -o \
		\( -name __pycache__ -o -name '*.pyc' -o -name '*.pyo' \
		   -o -name target -o -name run -o -name '*.log' \
		   -o -name '*.tmp' -o -name '*~' \) -print 2>/dev/null \
		| grep -v -e '/profiles/' -e '/overlay/' || true)"
	# 'run'/'target' só são artefato nos caminhos conhecidos do Ibex Fix;
	# filtrar para não acusar diretório legítimo com esse nome.
	_found="$(printf '%s\n' "$_found" | grep -v '^$' | while IFS= read -r _p; do
		case "$_p" in
		*/__pycache__|*.pyc|*.pyo|*.log|*.tmp|*~) echo "$_p" ;;
		*/backend/target|*/backend/run) echo "$_p" ;;
		esac
	done)"
	if [ -n "$_found" ]; then
		err "artefatos gerados em $_label (remova antes do pacote/ISO):"
		printf '%s\n' "$_found" | sed 's/^/  /' >&2
	fi
}

scan_tree "distro" "$PWD"

IBEX_INSTALLER_SRC="${IBEX_INSTALLER_SRC:-$PWD/../ibex-installer}"
if [ -d "$IBEX_INSTALLER_SRC" ]; then
	scan_tree "instalador (IBEX_INSTALLER_SRC)" "$IBEX_INSTALLER_SRC"
	# 2. Link de modules/README.md -> ../docs/MODULOS.md precisa
	#    existir no pacote distribuído (instalador/docs/).
	if [ ! -f "$IBEX_INSTALLER_SRC/docs/MODULOS.md" ]; then
		err "$IBEX_INSTALLER_SRC/docs/MODULOS.md não existe (link quebrado de modules/README.md)"
	fi
	# 3. Mesma fonte de verdade da política Nix: manifesto e helper
	#    referenciam IBEX_NIX_INSTALLER_SHA256 e o executor do
	#    manifesto está na allowlist do backend.
	_toml="$IBEX_INSTALLER_SRC/modules/nix-home-manager.toml"
	if [ -f "$_toml" ]; then
		grep -q 'IBEX_NIX_INSTALLER_SHA256' "$_toml" \
			|| err "manifesto nix-home-manager.toml não referencia IBEX_NIX_INSTALLER_SHA256"
		_exec="$(sed -n 's/^executor = "\(.*\)"/\1/p' "$_toml" | head -1)"
		if [ -z "$_exec" ]; then
			err "manifesto nix-home-manager.toml sem executor (cairia no executor shell genérico)"
		elif ! grep -rq "\"$_exec\"" "$IBEX_INSTALLER_SRC/backend/src/api.rs"; then
			err "executor '$_exec' do manifesto fora da allowlist em backend/src/api.rs"
		fi
	else
		err "manifesto $_toml não encontrado"
	fi
	grep -rq 'IBEX_NIX_INSTALLER_SHA256' "$IBEX_INSTALLER_SRC/backend/src/helper.rs" \
		|| err "helper.rs não referencia IBEX_NIX_INSTALLER_SHA256"
	grep -rq 'IBEX_ENABLE_NIX' "$IBEX_INSTALLER_SRC/backend/src/helper.rs" \
		|| err "helper.rs não referencia IBEX_ENABLE_NIX (política runtime da mídia)"
	grep -rq 'nix_available' "$IBEX_INSTALLER_SRC/backend/src/installer.rs" \
		|| err "status do instalador não expõe nix_available ao frontend"
else
	echo "AVISO: checkout do Ibex Fix não acessível em $IBEX_INSTALLER_SRC; checagem do instalador pulada." >&2
	if [ "${IBEX_REQUIRE_IBEX_INSTALLER_SRC:-0}" = "1" ]; then
		err "IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 e IBEX_INSTALLER_SRC inacessível"
	fi
fi

# 4. Contrato Nix da mídia (Fase 0A): fonte única runtime é
#    IBEX_ENABLE_NIX=1 E IBEX_NIX_INSTALLER_SHA256 válido (64 hex),
#    gravados sempre em /etc/conf.d/ibex-installer pelos genapkovl
#    installer/netiso. Fonte versionada em config.env (hash vazio
#    por padrão = Nix indisponível nesta mídia, falha fechada).
#    Nix habilitado sem hash válido = build falha.
case "${IBEX_ENABLE_NIX:-0}" in
0|1) ;;
*) err "IBEX_ENABLE_NIX inválido (esperado 0 ou 1)" ;;
esac
_hash="${IBEX_NIX_INSTALLER_SHA256:-}"
case "$_hash" in
"") ;;
*[!0-9a-fA-F]*)
	err "IBEX_NIX_INSTALLER_SHA256 com caracteres inválidos (esperado 64 hex)" ;;
*)
	if [ "${#_hash}" -ne 64 ]; then
		err "IBEX_NIX_INSTALLER_SHA256 com ${#_hash} caracteres (esperado 64 hex)"
	fi ;;
esac
if [ "${IBEX_ENABLE_NIX:-0}" = "1" ] && [ -z "$_hash" ]; then
	err "IBEX_ENABLE_NIX=1 sem IBEX_NIX_INSTALLER_SHA256: defina o hash auditado em config.env (não invente um) ou desligue o Nix"
fi
_nix_available=0
if [ "${IBEX_ENABLE_NIX:-0}" = "1" ] && [ "${#_hash}" -eq 64 ]; then
	case "$_hash" in
	*[!0-9a-fA-F]*) ;;
	*) _nix_available=1 ;;
	esac
fi

# 5. Barreira estática do contrato de release (sem gerar ISO):
#    alvos de ISO exigem IBEX_INSTALLER_SRC e os genapkovl gravam sempre o
#    conf.d do serviço com os dois valores exportados.
grep -q '^installer-iso: require-installer-src' Makefile \
	|| err "Makefile: installer-iso sem require-installer-src (IBEX_INSTALLER_SRC opcional geraria ISO sem conferir o checkout)"
grep -q '^netiso-iso: require-installer-src' Makefile \
	|| err "Makefile: netiso-iso sem require-installer-src (IBEX_INSTALLER_SRC opcional geraria ISO sem conferir o checkout)"
for _gen in profiles/genapkovl-installer.sh profiles/genapkovl-netiso.sh; do
	grep -q 'etc/conf.d/ibex-installer' "$_gen" \
		|| err "$_gen não grava /etc/conf.d/ibex-installer"
	grep -q 'export IBEX_ENABLE_NIX=' "$_gen" \
		|| err "$_gen não exporta IBEX_ENABLE_NIX no conf.d do serviço"
	grep -q 'export IBEX_NIX_INSTALLER_SHA256=' "$_gen" \
		|| err "$_gen não exporta IBEX_NIX_INSTALLER_SHA256 no conf.d do serviço"
	grep -q 'etc/init.d/ibex-installer' "$_gen" \
		|| err "$_gen não define o serviço ibex-installer (nome precisa casar com o conf.d)"
done

# 6. Contrato netiso contínua + parametrização de laboratório
#    (docs/netiso-continua.md): coerência completa da série do
#    bootstrap (ALPINE_VERSION X.Y.Z, ALPINE_BRANCH vX.Y e
#    APORTS_BRANCH X.Y-stable da MESMA série), série validada
#    embutida entre a mídia e mídia+2, canal https ou http
#    loopback estrito (lab) ou vazio, e o marcador da mídia
#    carregando media_series/validated_series/channel_url.
#    Defaults oficiais (3.25 + pin) inalterados: parametrizar
#    outra série pelo ambiente exige o conjunto coerente e
#    APORTS_COMMIT vazio (ou commit auditado daquela série).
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

_media_series="${ALPINE_BRANCH:-}"
_validated_series="${IBEX_VALIDATED_SERIES:-}"
_media_ok=0
_validated_ok=0
if valid_ibex_series "$_media_series"; then
	_media_ok=1
else
	err "ALPINE_BRANCH inválida '$_media_series' (esperado vX.Y canônico; nunca latest-stable/edge)"
fi
if valid_ibex_series "$_validated_series"; then
	_validated_ok=1
else
	err "IBEX_VALIDATED_SERIES inválida '$_validated_series' (esperado vX.Y canônico; nunca latest-stable/edge)"
fi
# ALPINE_VERSION X.Y.Z canônica e da mesma série do branch.
_version="${ALPINE_VERSION:-}"
_version_series=""
case "$_version" in
[0-9]*.[0-9]*.[0-9]*)
	_v_major="${_version%%.*}"
	_v_rest="${_version#*.}"
	_v_minor="${_v_rest%%.*}"
	_v_patch="${_v_rest#*.}"
	case "$_v_patch" in
	*.*) ;;
	*)
		_v_ok=1
		for _v_part in "$_v_major" "$_v_minor" "$_v_patch"; do
			case "$_v_part" in
			''|*[!0-9]*|0?*) _v_ok=0 ;;
			esac
			[ "${#_v_part}" -le 3 ] || _v_ok=0
		done
		[ "$_v_ok" -eq 1 ] && _version_series="v$_v_major.$_v_minor"
		;;
	esac
	;;
esac
if [ -z "$_version_series" ] || ! valid_ibex_series "$_version_series"; then
	err "ALPINE_VERSION inválida '$_version' (esperado X.Y.Z canônico, ex.: 3.25.1)"
elif [ "$_media_ok" -eq 1 ] && [ "$_version_series" != "$_media_series" ]; then
	err "ALPINE_VERSION $_version é da série $_version_series, mas ALPINE_BRANCH é $_media_series (bootstrap incoerente)"
fi
# APORTS_BRANCH X.Y-stable da mesma série da mídia.
if [ "$_media_ok" -eq 1 ]; then
	_expected_aports="${_media_series#v}-stable"
	if [ "${APORTS_BRANCH:-}" != "$_expected_aports" ]; then
		err "APORTS_BRANCH '${APORTS_BRANCH:-}' incoerente com a mídia $_media_series (esperado $_expected_aports)"
	fi
	# Repositórios do build derivados do branch, sem desvio.
	if [ "${REPO_MAIN:-}" != "https://dl-cdn.alpinelinux.org/alpine/$_media_series/main" ]; then
		err "REPO_MAIN '${REPO_MAIN:-}' fora da série da mídia $_media_series"
	fi
	if [ "${REPO_COMMUNITY:-}" != "https://dl-cdn.alpinelinux.org/alpine/$_media_series/community" ]; then
		err "REPO_COMMUNITY '${REPO_COMMUNITY:-}' fora da série da mídia $_media_series"
	fi
	# media_series declarada (se vier do ambiente) é a do bootstrap.
	case "${IBEX_MEDIA_SERIES:-}" in
	''|"$_media_series") ;;
	*) err "IBEX_MEDIA_SERIES '${IBEX_MEDIA_SERIES}' diverge do bootstrap ALPINE_BRANCH $_media_series" ;;
	esac
fi
# APORTS_COMMIT: vazio explícito desliga o pin (ponta da branch);
# preenchido, é hash git completo em minúsculas. O pin default
# do config.env é da série oficial default: parametrizar outra
# série sem desligar/trocar o pin geraria bootstrap híbrido.
case "${APORTS_COMMIT:-}" in
"") ;;
*[!0-9a-f]*)
	err "APORTS_COMMIT inválido (esperado vazio ou hash git de 40 hex minúsculos)" ;;
*)
	if [ "${#APORTS_COMMIT}" -ne 40 ]; then
		err "APORTS_COMMIT com ${#APORTS_COMMIT} caracteres (esperado vazio ou 40 hex)"
	fi ;;
esac
_default_branch="$(sed -n 's/^ALPINE_BRANCH="${ALPINE_BRANCH-\(v[0-9.]*\)}"$/\1/p' config.env | head -1)"
_default_pin="$(sed -n 's/^APORTS_COMMIT="${APORTS_COMMIT-\([0-9a-f]*\)}"$/\1/p' config.env | head -1)"
if [ -z "$_default_branch" ] || [ -z "$_default_pin" ]; then
	err "config.env sem defaults parametrizáveis de ALPINE_BRANCH/APORTS_COMMIT (expansão sem ':'; APORTS_COMMIT= vazio desliga o pin)"
elif [ "$_media_ok" -eq 1 ] && [ "$_media_series" != "$_default_branch" ] \
		&& [ "${APORTS_COMMIT:-}" = "$_default_pin" ]; then
	err "mídia $_media_series com o pin default da série oficial $_default_branch: defina APORTS_COMMIT= (ponta da branch) ou um commit auditado de $_media_series"
fi
# Janela da mídia também para a validada EMBUTIDA: nunca atrás
# da mídia (downgrade mudo) nem mais de 2 séries à frente (o
# instalador recusaria no preflight; recusar já no build).
if [ "$_media_ok" -eq 1 ] && [ "$_validated_ok" -eq 1 ]; then
	_distance=$(( $(ibex_series_rank "$_validated_series") - $(ibex_series_rank "$_media_series") ))
	if [ "$_distance" -lt 0 ]; then
		err "IBEX_VALIDATED_SERIES $_validated_series é anterior à mídia $_media_series (nunca downgrade mudo)"
	elif [ "$_distance" -gt 2 ]; then
		err "IBEX_VALIDATED_SERIES $_validated_series está $_distance séries à frente da mídia $_media_series (janela máxima: 2)"
	fi
fi
# Canal: https, http loopback estrito de laboratório ou vazio.
if ! valid_ibex_channel_url "${IBEX_CHANNEL_URL:-}"; then
	err "IBEX_CHANNEL_URL inválida '${IBEX_CHANNEL_URL:-}' (esperado vazio, https://<host>[:porta][/path] ou http://127.0.0.1|localhost[:porta][/path] de laboratório; http público/userinfo/host parecido com loopback recusa)"
fi
# Tag opcional do nome final da netiso (ex.: lab323).
case "${IBEX_ISO_TAG:-}" in
"") ;;
.*|-*|*..*|*[!A-Za-z0-9._-]*)
	err "IBEX_ISO_TAG inválida '${IBEX_ISO_TAG:-}' (esperado [A-Za-z0-9._-], sem começar com . ou - e sem ..)" ;;
*)
	if [ "${#IBEX_ISO_TAG}" -gt 64 ]; then
		err "IBEX_ISO_TAG com ${#IBEX_ISO_TAG} caracteres (máximo 64)"
	fi ;;
esac
for _field in media_series validated_series channel_url; do
	grep -q "^$_field=" profiles/genapkovl-netiso.sh \
		|| err "genapkovl-netiso.sh não grava $_field no marcador /etc/ibex-netiso"
done
# A regra de canal/série do genapkovl é a mesma daqui (bloco
# sincronizado) e o alvo lab encapsula o ambiente 3.23 sem
# hospedagem pública: canal loopback, pin desligado, diretórios
# separados e tag no nome final.
grep -q '^valid_ibex_channel_url()' profiles/genapkovl-netiso.sh \
	|| err "genapkovl-netiso.sh sem valid_ibex_channel_url (regra do canal dessincronizada)"
grep -q '127.0.0.1|localhost' profiles/genapkovl-netiso.sh \
	|| err "genapkovl-netiso.sh sem loopback estrito 127.0.0.1|localhost"
grep -q '^netiso-lab-323: require-installer-src' Makefile \
	|| err "Makefile: netiso-lab-323 sem require-installer-src"
grep -q 'IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt' Makefile \
	|| err "Makefile: netiso-lab-323 sem canal loopback http://127.0.0.1:18080/canal.txt"
grep -q 'APORTS_COMMIT= ' Makefile \
	|| err "Makefile: netiso-lab-323 sem APORTS_COMMIT= vazio (pin da série oficial vazaria para o lab)"
if [ -d "$IBEX_INSTALLER_SRC" ]; then
	grep -rq 'MEDIA_WINDOW_SERIES' "$IBEX_INSTALLER_SRC/backend/src/installer/series.rs" 2>/dev/null \
		|| err "backend sem janela de validade da mídia (installer/series.rs)"
	grep -rq 'latest-stable' "$IBEX_INSTALLER_SRC/backend/src/installer/series.rs" 2>/dev/null \
		|| err "backend sem recusa anti-híbrido de latest-stable (installer/series.rs)"
	grep -rq 'valid_channel_url' "$IBEX_INSTALLER_SRC/backend/src/installer/series.rs" 2>/dev/null \
		|| err "backend sem valid_channel_url (installer/series.rs)"
fi

if [ "$fail" -ne 0 ]; then
	echo "check-release-clean: FALHOU" >&2
	exit 1
fi
echo "check-release-clean: OK (sem artefatos, contratos Nix e netiso contínua válidos; IBEX_ENABLE_NIX=${IBEX_ENABLE_NIX:-0}, nix_available_nesta_midia=$_nix_available, midia=${ALPINE_BRANCH:-}, serie_validada=${IBEX_VALIDATED_SERIES:-}, canal=${IBEX_CHANNEL_URL:-embutido}, aports=${APORTS_BRANCH:-}@${APORTS_COMMIT:-ponta-da-branch})"
