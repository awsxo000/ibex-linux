#!/bin/sh
# Confere se packages-src/ibex-installer/ibex-installer-src.tar.gz corresponde ao
# checkout atual do Ibex Fix (IBEX_INSTALLER_SRC). Sem isto, "make netiso-iso"
# reaproveitava um .apk/tarball antigo sem perceber que o
# instalador mudou (descompasso real em 25/12/2026: frontend e
# modules do tarball divergiam do checkout).
#
# Uso: IBEX_INSTALLER_SRC=/caminho/do/ibex-installer sh scripts/check-installer-fresh.sh
# Sem checkout acessível, avisa e sai 0 (build só com o repo/
# local continua possível) — exceto com IBEX_REQUIRE_IBEX_INSTALLER_SRC=1,
# que transforma a ausência em erro. Com checkout e divergência,
# sai 1 com a instrução de regenerar ("make installer-package").
set -eu

cd "$(dirname "$0")/.."
IBEX_INSTALLER_SRC="${IBEX_INSTALLER_SRC:-$PWD/../ibex-installer}"
TARBALL="packages-src/ibex-installer/ibex-installer-src.tar.gz"

if [ ! -f "$TARBALL" ]; then
	echo "ERRO: $TARBALL não existe." >&2
	echo "Gere-o: make installer-package IBEX_INSTALLER_SRC=/caminho/do/ibex-installer" >&2
	exit 1
fi
if [ ! -x "$IBEX_INSTALLER_SRC/bin/ibex-installer" ]; then
	if [ "${IBEX_REQUIRE_IBEX_INSTALLER_SRC:-0}" = "1" ]; then
		echo "ERRO: IBEX_INSTALLER_SRC='$IBEX_INSTALLER_SRC' sem bin/ibex-installer executável" >&2
		echo "(IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 exige conferir a frescura)." >&2
		exit 1
	fi
	echo "AVISO: checkout do Ibex Fix não encontrado em '$IBEX_INSTALLER_SRC';" >&2
	echo "       frescura de $TARBALL NÃO conferida." >&2
	echo "       Para conferir: IBEX_INSTALLER_SRC=/caminho/do/ibex-installer sh scripts/check-installer-fresh.sh" >&2
	exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/tarball" "$tmp/checkout/bin"
tar -xzf "$TARBALL" -C "$tmp/tarball"
cp "$IBEX_INSTALLER_SRC/bin/ibex-installer" "$tmp/checkout/bin/"
cp -R "$IBEX_INSTALLER_SRC/modules" "$IBEX_INSTALLER_SRC/frontend" "$tmp/checkout/"
cp "$IBEX_INSTALLER_SRC/install-helper.sh" "$IBEX_INSTALLER_SRC/LICENSE" "$tmp/checkout/"

# Manifesto sha256 ordenado por caminho, dos dois lados.
manifest() {
	(cd "$1" && find . -type f -exec sha256sum {} + | sort -k 2)
}
manifest "$tmp/tarball/ibex-installer-src" > "$tmp/tarball.manifest"
manifest "$tmp/checkout" > "$tmp/checkout.manifest"

if cmp -s "$tmp/tarball.manifest" "$tmp/checkout.manifest"; then
	echo "==> Ibex Fix: $TARBALL corresponde a $IBEX_INSTALLER_SRC"
	sha256sum "$TARBALL"
	exit 0
fi

echo "ERRO: $TARBALL está DESATUALIZADO em relação a $IBEX_INSTALLER_SRC." >&2
echo "Arquivos divergentes (hash ou presença):" >&2
# Linhas só de um lado, resumidas pelo caminho.
awk '{print $2}' "$tmp/tarball.manifest" | sort > "$tmp/a"
awk '{print $2}' "$tmp/checkout.manifest" | sort > "$tmp/b"
comm -3 "$tmp/a" "$tmp/b" | sed 's/^/  /' >&2 || true
join -j 2 "$tmp/tarball.manifest" "$tmp/checkout.manifest" 2>/dev/null \
	| awk '$2 != $3 {print "  " $1}' >&2 || true
echo "Regenere o pacote antes da ISO:" >&2
echo "  make installer-package IBEX_INSTALLER_SRC=$IBEX_INSTALLER_SRC" >&2
exit 1
