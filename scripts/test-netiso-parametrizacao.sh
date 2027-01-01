#!/bin/sh
# Testes da parametrização lab da netiso (docs/netiso-continua.md,
# "Laboratório 3.23"): config.env sobrescrevível com defaults
# oficiais inalterados, coerência de série/canal no
# check-release-clean e no genapkovl-netiso, stamp do workdir e
# tag no build-iso, e o alvo make netiso-lab-323 em dry-run.
# NÃO gera ISO: os casos de build-iso param de propósito no
# portão do IBEX_INSTALLER_SRC (inexistente) depois do stamp, antes de
# ferramentas/clone/mkimage.
#
# Uso: sh scripts/test-netiso-parametrizacao.sh
set -u

cd "$(dirname "$0")/.."
DISTRO="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
mkdir -p "$TMP/home"

pass=0
fail=0
skip=0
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

# Ibex Fix mínimo que satisfaz as conferências estáticas do
# check-release-clean (o checkout real pode ter backend/target
# e backend/run de desenvolvimento, que o check reprova por
# higiene — isso não é o objeto destes testes).
mkdir -p "$TMP/ibex-installer/docs" "$TMP/ibex-installer/modules" \
	"$TMP/ibex-installer/backend/src/installer" "$TMP/ibex-installer/frontend"
echo "# módulos" > "$TMP/ibex-installer/docs/MODULOS.md"
cat > "$TMP/ibex-installer/modules/nix-home-manager.toml" <<'EOF'
executor = "nix-home-manager"
# IBEX_NIX_INSTALLER_SHA256
EOF
echo '"nix-home-manager"' > "$TMP/ibex-installer/backend/src/api.rs"
echo 'IBEX_NIX_INSTALLER_SHA256 IBEX_ENABLE_NIX' > "$TMP/ibex-installer/backend/src/helper.rs"
echo 'nix_available' > "$TMP/ibex-installer/backend/src/installer.rs"
echo 'MEDIA_WINDOW_SERIES latest-stable valid_channel_url' \
	> "$TMP/ibex-installer/backend/src/installer/series.rs"
echo '<html></html>' > "$TMP/ibex-installer/frontend/index.html"

LAB_ENV="ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable APORTS_COMMIT= IBEX_MEDIA_SERIES=v3.23 IBEX_VALIDATED_SERIES=v3.23 IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt IBEX_ISO_TAG=lab323"

# check_ok/check_fail <desc> <trecho> [VAR=valor ...]
# Ambiente limpo (env -i): só o que o caso declara.
check_ok() {
	_desc="$1"; _trecho="$2"; shift 2
	_out="$(env -i PATH="$PATH" HOME="$TMP/home" IBEX_INSTALLER_SRC="$TMP/ibex-installer" \
		"$@" sh scripts/check-release-clean.sh 2>&1)"
	_rc=$?
	if [ "$_rc" -ne 0 ]; then
		not_ok "$_desc (check devia passar, rc=$_rc)" "$_out"
	else
		assert_contains "$_desc" "$_out" "$_trecho"
	fi
}
check_fail() {
	_desc="$1"; _trecho="$2"; shift 2
	_out="$(env -i PATH="$PATH" HOME="$TMP/home" IBEX_INSTALLER_SRC="$TMP/ibex-installer" \
		"$@" sh scripts/check-release-clean.sh 2>&1)"
	_rc=$?
	if [ "$_rc" -eq 0 ]; then
		not_ok "$_desc (check devia recusar)" "$_out"
	else
		assert_contains "$_desc" "$_out" "$_trecho"
	fi
}

echo "== config.env: defaults oficiais e sobrescrita =="
_out="$(env -i PATH="$PATH" sh -c '. ./config.env; echo "$ALPINE_VERSION $ALPINE_BRANCH $APORTS_BRANCH $APORTS_COMMIT $IBEX_VALIDATED_SERIES [$IBEX_CHANNEL_URL] $REPO_MAIN"')"
assert_contains "defaults oficiais 3.25 + pin" "$_out" \
	"3.25.1 v3.25 3.25-stable c279bda24d84d3e5d48a585a93cdaf7313b5bf83 v3.25 [] https://dl-cdn.alpinelinux.org/alpine/v3.25/main"
_out="$(env -i PATH="$PATH" ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 \
	APORTS_BRANCH=3.23-stable APORTS_COMMIT= \
	sh -c '. ./config.env; echo "$ALPINE_VERSION $ALPINE_BRANCH $APORTS_BRANCH [$APORTS_COMMIT] $REPO_COMMUNITY"')"
assert_contains "sobrescrita lab + APORTS_COMMIT vazio desliga pin" "$_out" \
	"3.23.8 v3.23 3.23-stable [] https://dl-cdn.alpinelinux.org/alpine/v3.23/community"
_out="$(env -i PATH="$PATH" ALPINE_VERSION= sh -c '. ./config.env; echo "[$ALPINE_VERSION]"')"
assert_contains "vazio explícito não cai no default em silêncio" "$_out" "[]"

echo "== check-release-clean: positivos =="
check_ok "oficial (defaults)" "midia=v3.25"
check_ok "oficial mostra pin" "aports=3.25-stable@c279bda2"
# shellcheck disable=SC2086
check_ok "lab 3.23 completo" "midia=v3.23" $LAB_ENV
# shellcheck disable=SC2086
check_ok "lab mostra canal loopback" "canal=http://127.0.0.1:18080/canal.txt" $LAB_ENV
# shellcheck disable=SC2086
check_ok "lab sem pin (ponta da branch)" "aports=3.23-stable@ponta-da-branch" $LAB_ENV
check_ok "validada mídia+2 (v3.23 -> v3.25)" "serie_validada=v3.25" \
	ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable \
	APORTS_COMMIT= IBEX_VALIDATED_SERIES=v3.25
check_ok "canal https" "canal=https://exemplo.invalid/ibex/canal.txt" \
	IBEX_CHANNEL_URL=https://exemplo.invalid/ibex/canal.txt
check_ok "canal http localhost com porta/path" "check-release-clean: OK" \
	IBEX_CHANNEL_URL=http://localhost:18080/canal.txt
check_ok "commit auditado de outra série" "check-release-clean: OK" \
	ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable \
	APORTS_COMMIT=0123456789abcdef0123456789abcdef01234567 \
	IBEX_VALIDATED_SERIES=v3.23

echo "== check-release-clean: negativos de coerência =="
check_fail "versão sem branch/aports coerentes" "ALPINE_VERSION 3.23.8 é da série v3.23" \
	ALPINE_VERSION=3.23.8
check_fail "branch sem versão/aports/pin coerentes" "incoerente" \
	ALPINE_BRANCH=v3.23
check_fail "aports de outra série" "APORTS_BRANCH '3.25-stable' incoerente" \
	ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.25-stable \
	APORTS_COMMIT= IBEX_VALIDATED_SERIES=v3.23
check_fail "aports master" "APORTS_BRANCH 'master' incoerente" \
	APORTS_BRANCH=master
check_fail "pin default vazando para outra série" "pin default da série oficial" \
	ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable \
	IBEX_VALIDATED_SERIES=v3.23
check_fail "commit curto" "APORTS_COMMIT com 6 caracteres" APORTS_COMMIT=abc123
check_fail "commit maiúsculo" "APORTS_COMMIT inválido" \
	APORTS_COMMIT=0123456789ABCDEF0123456789ABCDEF01234567
check_fail "versão vazia explícita" "ALPINE_VERSION inválida ''" ALPINE_VERSION=
check_fail "branch vazia explícita" "ALPINE_BRANCH inválida ''" ALPINE_BRANCH=
check_fail "aports vazia explícita" "APORTS_BRANCH '' incoerente" APORTS_BRANCH=
check_fail "versão com zero à esquerda" "ALPINE_VERSION inválida '3.23.08'" \
	ALPINE_VERSION=3.23.08 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable \
	APORTS_COMMIT= IBEX_VALIDATED_SERIES=v3.23
check_fail "validada atrás da mídia" "anterior à mídia" \
	IBEX_VALIDATED_SERIES=v3.24
check_fail "validada mídia+3" "janela máxima: 2" \
	ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 APORTS_BRANCH=3.23-stable \
	APORTS_COMMIT= IBEX_VALIDATED_SERIES=v3.26
check_fail "validada latest-stable" "IBEX_VALIDATED_SERIES inválida 'latest-stable'" \
	IBEX_VALIDATED_SERIES=latest-stable
check_fail "media_series divergente do bootstrap" "diverge do bootstrap" \
	IBEX_MEDIA_SERIES=v3.23
check_fail "tag com path traversal" "IBEX_ISO_TAG inválida" IBEX_ISO_TAG=../evil
check_fail "tag com espaço" "IBEX_ISO_TAG inválida" "IBEX_ISO_TAG=a b"

echo "== check-release-clean: negativos de canal =="
for _url in \
	"http://exemplo.invalid/canal.txt" \
	"http://127.0.0.1.evil.example/canal.txt" \
	"http://localhost.evil.example/canal.txt" \
	"http://evil.example@127.0.0.1/canal.txt" \
	"https://user@exemplo.invalid/canal.txt" \
	"http://127.0.0.1@evil.example/canal.txt" \
	"http://127.1/canal.txt" \
	"http://LOCALHOST/canal.txt" \
	"http://127.0.0.2/canal.txt" \
	"https://127.0.0.1.evil.example/canal.txt" \
	"https://exemplo.invalid:0/canal.txt" \
	"https://exemplo.invalid:65536/canal.txt" \
	"https://exemplo.invalid/canal.txt?x=1" \
	"ftp://127.0.0.1/canal.txt"; do
	check_fail "canal recusa $_url" "IBEX_CHANNEL_URL inválida" \
		IBEX_CHANNEL_URL="$_url"
done

echo "== regra sincronizada check x genapkovl =="
sed -n '/^# --- Regra do canal/,/^# --- fim da regra/p' \
	scripts/check-release-clean.sh > "$TMP/regra-check.sh"
sed -n '/^# --- Regra do canal/,/^# --- fim da regra/p' \
	profiles/genapkovl-netiso.sh > "$TMP/regra-gen.sh"
if cmp -s "$TMP/regra-check.sh" "$TMP/regra-gen.sh" \
	&& [ -s "$TMP/regra-check.sh" ]; then
	ok "bloco valid_ibex_channel_url idêntico nos dois scripts"
else
	not_ok "bloco valid_ibex_channel_url idêntico nos dois scripts" \
		"$(diff "$TMP/regra-check.sh" "$TMP/regra-gen.sh" 2>&1)"
fi
_out="$(sh -c '
	. "$1"
	for u in "https://exemplo.invalid/canal.txt" \
		"http://127.0.0.1:18080/canal.txt" \
		"http://localhost/canal.txt" ""; do
		valid_ibex_channel_url "$u" || echo "recusou-ok [$u]"
	done
	for u in "http://exemplo.invalid/canal.txt" \
		"http://127.0.0.1.evil.example/canal.txt" \
		"https://user@exemplo.invalid/canal.txt"; do
		valid_ibex_channel_url "$u" && echo "aceitou-evil [$u]"
	done
	echo fim' _ "$TMP/regra-gen.sh")"
assert_contains "validador do genapkovl: matriz direta" "$_out" "fim"
assert_not_contains "validador do genapkovl: sem falso aceite/recusa" \
	"$_out" "evil"
assert_not_contains "validador do genapkovl: sem recusar válido" \
	"$_out" "recusou-ok"

echo "== genapkovl-netiso: marcador lab e recusas =="
mkdir -p "$TMP/gen" "$TMP/netiso-repo/x86_64"
_out="$(cd "$TMP/gen" && env -i PATH="$PATH" HOME="$TMP/home" \
	IBEX_MEDIA_SERIES=v3.23 IBEX_VALIDATED_SERIES=v3.26 \
	IBEX_NETISO_REPO="$TMP/netiso-repo" \
	sh "$DISTRO/profiles/genapkovl-netiso.sh" ibex 2>&1)"
_rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "genapkovl validada mídia+3 recusa" "$_out"
else
	assert_contains "genapkovl validada mídia+3 recusa" "$_out" "janela máxima: 2"
fi
_out="$(cd "$TMP/gen" && env -i PATH="$PATH" HOME="$TMP/home" \
	IBEX_CHANNEL_URL=http://exemplo.invalid/canal.txt \
	IBEX_NETISO_REPO="$TMP/netiso-repo" \
	sh "$DISTRO/profiles/genapkovl-netiso.sh" ibex 2>&1)"
_rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "genapkovl canal http público recusa" "$_out"
else
	assert_contains "genapkovl canal http público recusa" "$_out" \
		"IBEX_CHANNEL_URL inválida"
fi
if [ "$(id -u)" = "0" ] || command -v fakeroot >/dev/null 2>&1; then
	_prefix=""
	[ "$(id -u)" = "0" ] || _prefix="fakeroot"
	_out="$(cd "$TMP/gen" && env -i PATH="$PATH" HOME="$TMP/home" \
		IBEX_MEDIA_SERIES=v3.23 IBEX_VALIDATED_SERIES=v3.23 \
		IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt \
		IBEX_NETISO_REPO="$TMP/netiso-repo" \
		$_prefix sh "$DISTRO/profiles/genapkovl-netiso.sh" ibex 2>&1)"
	_rc=$?
	if [ "$_rc" -ne 0 ]; then
		not_ok "genapkovl lab gera apkovl" "$_out"
	else
		_marker="$(tar -xzOf "$TMP/gen/ibex.apkovl.tar.gz" etc/ibex-netiso 2>&1)"
		assert_contains "marcador media_series lab" "$_marker" "media_series=v3.23"
		assert_contains "marcador validated_series lab" "$_marker" \
			"validated_series=v3.23"
		assert_contains "marcador channel_url loopback" "$_marker" \
			"channel_url=http://127.0.0.1:18080/canal.txt"
	fi
else
	skip=$((skip + 1))
	echo "skip - genapkovl lab gera apkovl (sem root/fakeroot p/ chown)"
fi

echo "== build-iso: stamp do workdir e tag (sem gerar ISO) =="
# IBEX_INSTALLER_SRC inexistente + IBEX_REQUIRE_IBEX_INSTALLER_SRC=0: o check passa
# com aviso, o stamp roda e o portão do Ibex Fix barra antes de
# ferramentas/clone/mkimage. Nenhuma ISO é gerada nestes casos.
build_lab() { # workdir [VAR=valor ...]
	_work="$1"; shift
	env -i PATH="$PATH" HOME="$TMP/home" PROFILE=netiso \
		ALPINE_VERSION=3.23.8 ALPINE_BRANCH=v3.23 \
		APORTS_BRANCH=3.23-stable APORTS_COMMIT= \
		IBEX_MEDIA_SERIES=v3.23 IBEX_VALIDATED_SERIES=v3.23 \
		IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt \
		IBEX_ISO_TAG=lab323 \
		OUTDIR="$TMP/out-lab" WORKDIR="$_work" \
		APORTS_DIR="$TMP/aports-lab" \
		IBEX_INSTALLER_SRC="$TMP/sem-ibex-installer" IBEX_REQUIRE_IBEX_INSTALLER_SRC=0 \
		"$@" sh scripts/build-iso.sh 2>&1
}
mkdir -p "$TMP/work-fresco"
_out="$(build_lab "$TMP/work-fresco")"; _rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "build lab para no portão do Ibex Fix" "$_out"
else
	assert_contains "build lab registra stamp e para no Ibex Fix" "$_out" \
		"Stamp do workdir registrado (v3.23"
	assert_contains "build lab não passa do portão do Ibex Fix" "$_out" \
		"IBEX_INSTALLER_SRC obrigatório"
fi
_stamp="$(cat "$TMP/work-fresco/.ibex-build-stamp" 2>/dev/null)"
assert_contains "stamp guarda branch" "$_stamp" "alpine_branch=v3.23"
assert_contains "stamp guarda repos" "$_stamp" \
	"repo_main=https://dl-cdn.alpinelinux.org/alpine/v3.23/main"
if [ -e "$TMP/aports-lab" ]; then
	not_ok "APORTS_DIR não é clonado antes do portão do Ibex Fix" ""
else
	ok "APORTS_DIR não é clonado antes do portão do Ibex Fix"
fi
_out="$(build_lab "$TMP/work-fresco")"; _rc=$?
assert_contains "reuso com stamp da mesma série passa do stamp" "$_out" \
	"Workdir conferido pelo stamp (v3.23)"
mkdir -p "$TMP/work-oficial"
printf 'alpine_branch=v3.25\nrepo_main=https://dl-cdn.alpinelinux.org/alpine/v3.25/main\nrepo_community=https://dl-cdn.alpinelinux.org/alpine/v3.25/community\n' \
	> "$TMP/work-oficial/.ibex-build-stamp"
_out="$(build_lab "$TMP/work-oficial")"; _rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "workdir de outra série recusa" "$_out"
else
	assert_contains "workdir de outra série recusa" "$_out" \
		"workdir '$TMP/work-oficial' é de outra série/repos"
fi
assert_not_contains "recusa de stamp é antes do portão do Ibex Fix" "$_out" \
	"IBEX_INSTALLER_SRC obrigatório"
mkdir -p "$TMP/work-legado/apkroot-x86_64"
_out="$(build_lab "$TMP/work-legado")"; _rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "workdir legado sem stamp recusa" "$_out"
else
	assert_contains "workdir legado sem stamp recusa" "$_out" \
		"cache sem stamp (série desconhecida)"
fi
_out="$(env -i PATH="$PATH" HOME="$TMP/home" PROFILE=kde \
	IBEX_ISO_TAG=lab323 OUTDIR="$TMP/out-lab" \
	WORKDIR="$TMP/work-tag" APORTS_DIR="$TMP/aports-lab" \
	sh scripts/build-iso.sh 2>&1)"; _rc=$?
if [ "$_rc" -eq 0 ]; then
	not_ok "IBEX_ISO_TAG fora da netiso recusa" "$_out"
else
	assert_contains "IBEX_ISO_TAG fora da netiso recusa" "$_out" \
		"IBEX_ISO_TAG só se aplica ao perfil netiso"
fi
# APORTS_DIR/tag no caminho real do build (conferência estática;
# o build completo é a prova na AlpineX, não aqui).
for _trecho in 'git clone --depth=1 --branch "$APORTS_BRANCH"' \
	'"$APORTS_DIR"' 'NETISO_REPO="$APORTS_DIR/scripts/netiso-repo"' \
	'cd $APORTS_DIR/scripts' \
	'ibex-netiso-$(date +%Y%m%d)${IBEX_ISO_TAG:+-$IBEX_ISO_TAG}_$ARCH.iso'; do
	if grep -qF "$_trecho" scripts/build-iso.sh; then
		ok "build-iso contém: $_trecho"
	else
		not_ok "build-iso contém: $_trecho" ""
	fi
done

echo "== Makefile: alvo lab em dry-run =="
if command -v make >/dev/null 2>&1; then
	_out="$(make -n netiso-lab-323 IBEX_INSTALLER_SRC="$TMP/ibex-installer" 2>&1)"
	for _trecho in 'ALPINE_VERSION="3.23.8"' 'ALPINE_BRANCH=v3.23' \
		'APORTS_BRANCH=3.23-stable' 'APORTS_COMMIT= ' \
		'IBEX_VALIDATED_SERIES=v3.23' \
		'IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt' \
		'IBEX_ISO_TAG=lab323' 'out-lab323' 'work-lab323' \
		'aports-lab323' 'scripts/check-release-clean.sh' \
		'scripts/build-iso.sh'; do
		assert_contains "make netiso-lab-323: $_trecho" "$_out" "$_trecho"
	done
	_out="$(make -n netiso-lab-323 IBEX_INSTALLER_SRC="$TMP/ibex-installer" \
		NETISO_LAB323_ALPINE_VERSION=3.23.9 2>&1)"
	assert_contains "patch lab é variável" "$_out" 'ALPINE_VERSION="3.23.9"'
	_out="$(make -n netiso-iso IBEX_INSTALLER_SRC="$TMP/ibex-installer" 2>&1)"
	assert_not_contains "netiso oficial sem ambiente lab" "$_out" "lab323"
	assert_not_contains "netiso oficial sem canal loopback" "$_out" \
		"127.0.0.1:18080"
else
	skip=$((skip + 1))
	echo "skip - Makefile dry-run (make ausente)"
fi

echo
echo "test-netiso-parametrizacao: $pass ok, $fail falhas, $skip skips"
[ "$fail" -eq 0 ]
