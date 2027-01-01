#!/bin/sh
# Roda DENTRO de um ambiente Alpine (host Alpine, container ou chroot).
# Gera a ISO com o mkimage oficial do aports.
set -eu

cd "$(dirname "$0")/.."
. ./config.env

# Diretórios do build, sobrescrevíveis pelo ambiente. Defaults
# oficiais inalterados (out/, work/, aports/); o laboratório de
# outra série (make netiso-lab-323) usa out/work/aports
# SEPARADOS para nunca misturar cache/checkout com o oficial.
OUTDIR="${OUTDIR:-$PWD/out}"
WORKDIR="${WORKDIR:-$PWD/work}"
APORTS_DIR="${APORTS_DIR:-$PWD/aports}"
# Relativo = a partir da raiz da distro (o mkimage roda de
# $APORTS_DIR/scripts; caminho relativo mudaria de sentido lá).
case "$OUTDIR" in /*) ;; *) OUTDIR="$PWD/$OUTDIR" ;; esac
case "$WORKDIR" in /*) ;; *) WORKDIR="$PWD/$WORKDIR" ;; esac
case "$APORTS_DIR" in /*) ;; *) APORTS_DIR="$PWD/$APORTS_DIR" ;; esac
# Os caminhos são interpolados no comando do mkimage (su/eval):
# charset fechado, sem espaço/aspas/metacaractere de shell.
for _dir in "$OUTDIR" "$WORKDIR" "$APORTS_DIR"; do
	case "$_dir" in
	*[!A-Za-z0-9._/-]*)
		echo "ERRO: caminho de build com caractere não suportado: $_dir" >&2
		echo "Use só [A-Za-z0-9._/-] em OUTDIR/WORKDIR/APORTS_DIR." >&2
		exit 1 ;;
	esac
done
case "$APORTS_DIR" in
/|"$PWD"|"$OUTDIR"|"$WORKDIR")
	echo "ERRO: APORTS_DIR '$APORTS_DIR' não pode ser a raiz da distro nem OUTDIR/WORKDIR." >&2
	exit 1 ;;
esac
# Tag opcional do nome final da netiso (ex.: IBEX_ISO_TAG=lab323
# -> ibex-netiso-<data>-lab323_<arch>.iso). Só netiso: nos outros
# perfis o nome é do mkimage e a tag seria ignorada em silêncio.
IBEX_ISO_TAG="${IBEX_ISO_TAG:-}"
case "$IBEX_ISO_TAG" in
"") ;;
.*|-*|*..*|*[!A-Za-z0-9._-]*)
	echo "ERRO: IBEX_ISO_TAG inválida '$IBEX_ISO_TAG' (esperado [A-Za-z0-9._-], sem começar com . ou - e sem ..)" >&2
	exit 1 ;;
*)
	if [ "${#IBEX_ISO_TAG}" -gt 64 ]; then
		echo "ERRO: IBEX_ISO_TAG com ${#IBEX_ISO_TAG} caracteres (máximo 64)" >&2
		exit 1
	fi
	if [ "$PROFILE" != "netiso" ]; then
		echo "ERRO: IBEX_ISO_TAG só se aplica ao perfil netiso (PROFILE='$PROFILE')." >&2
		exit 1
	fi ;;
esac
mkdir -p "$OUTDIR" "$WORKDIR" "$HOME/tmp"
export TMPDIR="$HOME/tmp"

# Higiene/contrato de release (Fase 0) CEDO, antes de qualquer
# cache/clone/ISO: artefatos fora do pacote, contrato Nix e
# coerência da série parametrizada (versão/branch/aports,
# validada na janela da mídia, canal https ou loopback estrito
# de laboratório). IBEX_ENABLE_NIX=1 sem hash auditado falha
# aqui. Os valores são exportados para os genapkovl gravarem
# /etc/conf.d/ibex-installer e o marcador /etc/ibex-netiso.
IBEX_REQUIRE_IBEX_INSTALLER_SRC="${IBEX_REQUIRE_IBEX_INSTALLER_SRC:-0}" \
	IBEX_INSTALLER_SRC="${IBEX_INSTALLER_SRC:-$PWD/../ibex-installer}" sh scripts/check-release-clean.sh
export IBEX_ENABLE_NIX="${IBEX_ENABLE_NIX:-0}"
export IBEX_NIX_INSTALLER_SHA256="${IBEX_NIX_INSTALLER_SHA256:-}"
export IBEX_MEDIA_SERIES="${IBEX_MEDIA_SERIES:-$ALPINE_BRANCH}"
export IBEX_VALIDATED_SERIES="${IBEX_VALIDATED_SERIES:-$ALPINE_BRANCH}"
export IBEX_CHANNEL_URL="${IBEX_CHANNEL_URL:-}"

# Stamp do workdir: o cache do mkimage (apkroot, seções) é da
# série que o criou. Reaproveitar workdir de outra série (ex.:
# cache oficial v3.25 num build lab v3.23) geraria bootstrap
# híbrido em silêncio — recusa antes de tocar em qualquer
# cache. Workdir legado sem stamp e com conteúdo também recusa
# (série desconhecida): limpe o workdir ou use um separado.
_stamp_file="$WORKDIR/.ibex-build-stamp"
_stamp_expected="$(printf 'alpine_branch=%s\nrepo_main=%s\nrepo_community=%s\n' \
	"$ALPINE_BRANCH" "$REPO_MAIN" "$REPO_COMMUNITY")"
if [ -f "$_stamp_file" ]; then
	_stamp_found="$(cat "$_stamp_file")"
	if [ "$_stamp_found" != "$_stamp_expected" ]; then
		echo "ERRO: workdir '$WORKDIR' é de outra série/repos; recusando reaproveitar o cache." >&2
		echo "Stamp encontrado:" >&2
		printf '%s\n' "$_stamp_found" | sed 's/^/  /' >&2
		echo "Esperado para este build:" >&2
		printf '%s\n' "$_stamp_expected" | sed 's/^/  /' >&2
		echo "Use um WORKDIR separado para esta série ou limpe o workdir." >&2
		exit 1
	fi
	echo "==> Workdir conferido pelo stamp ($ALPINE_BRANCH)"
elif [ -n "$(ls -A "$WORKDIR" 2>/dev/null)" ]; then
	echo "ERRO: workdir '$WORKDIR' tem cache sem stamp (série desconhecida); recusando reaproveitar." >&2
	echo "Limpe o workdir ou use um WORKDIR separado (ex.: o do make netiso-lab-323)." >&2
	exit 1
else
	printf '%s\n' "$_stamp_expected" > "$_stamp_file"
	echo "==> Stamp do workdir registrado ($ALPINE_BRANCH em $WORKDIR)"
fi

# Contrato de release (Fase 0A): perfil com instalador exige o
# checkout do Ibex Fix (IBEX_INSTALLER_SRC) para conferir frescura, documentação
# e allowlist antes de gerar qualquer ISO — mesmo chamando este
# script direto, fora dos alvos installer-iso/netiso-iso do
# Makefile (que já barram com require-installer-src). Auditoria isolada
# permissiva é só o "make check-release" sem gerar ISO.
case "$PROFILE" in
installer|netiso)
	IBEX_INSTALLER_SRC="${IBEX_INSTALLER_SRC:-$PWD/../ibex-installer}"
	if [ ! -d "$IBEX_INSTALLER_SRC" ] \
		|| [ ! -f "$IBEX_INSTALLER_SRC/docs/MODULOS.md" ] \
		|| [ ! -f "$IBEX_INSTALLER_SRC/modules/nix-home-manager.toml" ] \
		|| [ ! -f "$IBEX_INSTALLER_SRC/frontend/index.html" ] \
		|| [ ! -f "$IBEX_INSTALLER_SRC/backend/src/helper.rs" ]; then
		echo "ERRO: IBEX_INSTALLER_SRC obrigatório para gerar ISO '$PROFILE'." >&2
		echo "  IBEX_INSTALLER_SRC='$IBEX_INSTALLER_SRC' não é um checkout completo do Ibex Fix" >&2
		echo "  (esperado: backend/, frontend/, modules/ e docs/MODULOS.md)." >&2
		echo "  Exemplo: make netiso-iso IBEX_INSTALLER_SRC=/caminho/do/ibex-installer" >&2
		exit 1
	fi
	export IBEX_REQUIRE_IBEX_INSTALLER_SRC=1
	;;
esac

# Pacotes nossos que não existem nos repositórios oficiais e vêm do
# repositório local: sem eles o mkimage falharia no meio com um erro
# críptico de dependência; melhor parar aqui com a instrução certa.
# - ibex-wallpapers: wallpapers/identidade do Ibex Linux, na
#   lista do KDE (perfis kde e installer).
# - ibex-installer: assistente/instalador (só perfil installer).
require_local_pkg() {
	if ! ls "$PWD"/repo/"$ARCH"/"$1"-*.apk >/dev/null 2>&1; then
		echo "ERRO: perfil '$PROFILE' exige o pacote $1 no" >&2
		echo "repositório local (repo/$ARCH/$1-*.apk não encontrado)." >&2
		echo "Gere-o antes de buildar a ISO:" >&2
		echo "  $2" >&2
		exit 1
	fi
	echo "==> Pacote $1 presente no repositório local"
}
case "$PROFILE" in
kde|installer)
	require_local_pkg ibex-wallpapers "make wallpapers-package"
	;;
esac
if [ "$PROFILE" = "installer" ]; then
	require_local_pkg ibex-installer \
		"make installer-package IBEX_INSTALLER_SRC=/caminho/do/ibex-installer  # e depois: make installer-iso"
fi
# Netiso: o repo local embutido no apkovl leva os pacotes próprios
# (ibex-installer, wallpapers, meta desktop). Sem
# qualquer um deles a ISO nasceria quebrada — parar aqui, com a
# instrução certa, em vez de falhar no meio do mkimage.
if [ "$PROFILE" = "netiso" ]; then
	require_local_pkg ibex-installer \
		"make installer-package IBEX_INSTALLER_SRC=/caminho/do/ibex-installer  # e depois: make netiso-iso"
	require_local_pkg ibex-wallpapers "make wallpapers-package"
	require_local_pkg ibex-desktop \
		"sh scripts/build-local-repo.sh ibex-desktop"
fi

# Frescura do Ibex Fix: ISO installer/netiso com tarball/.apk velho em
# relacao ao checkout e o descompasso que ja aconteceu; parar aqui
# com a instrucao. Nestes perfis o checkout é obrigatório (acima).
case "$PROFILE" in
installer|netiso)
	IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 IBEX_INSTALLER_SRC="$IBEX_INSTALLER_SRC" sh scripts/check-installer-fresh.sh
	;;
esac

echo "==> Instalando ferramentas de build"
# Sem root (ex.: AlpineX do Wilson, doas com senha) o apk add falha;
# se as ferramentas já estiverem instaladas, segue sem ele.
if [ "$(id -u)" = "0" ]; then
	apk add --no-cache abuild alpine-conf alpine-sdk syslinux xorriso \
		squashfs-tools grub grub-efi mtools dosfstools git bash fakeroot
else
	for _tool in abuild xorriso mksquashfs grub-mkimage mkfs.vfat git bash fakeroot; do
		command -v "$_tool" >/dev/null 2>&1 || {
			echo "ERRO: ferramenta $_tool ausente e build sem root." >&2
			echo "Instale como root: apk add abuild alpine-conf alpine-sdk syslinux xorriso squashfs-tools grub grub-efi mtools dosfstools git bash fakeroot" >&2
			exit 1
		}
	done
	echo "==> Ferramentas presentes (build sem root)"
fi

if ! id build >/dev/null 2>&1; then
	if [ "$(id -u)" = "0" ]; then
		echo "==> Criando usuário de build"
		adduser -D build -G abuild
	else
		# Sem root nao da para criar usuario (adduser falharia e,
		# com set -e, mataria o build): segue como o usuario atual;
		# a geracao de chave abaixo ja tem fallback sem su build.
		echo "==> Usuario 'build' ausente e build sem root: seguindo como $(id -un)"
	fi
fi

echo "==> Gerando chaves de assinatura (se ainda não existirem)"
# Preferimos gerar como usuário build; em ambientes restritos (ex.: chroot
# via bubblewrap, onde su não consegue trocar de grupo) caímos para root.
BUILD_AS_ROOT=0
# -n = não-interativo (sem isso o abuild-keygen espera um Enter no terminal
# e o build trava). PACKAGER define o nome do arquivo da chave.
# PACKAGER vem de config.env (sobrescrevivel pelo ambiente).
export PACKAGER="${PACKAGER:-Ibex Linux Builder <builder@ibex.local>}"
if ! ls /home/build/.config/abuild/*.rsa >/dev/null 2>&1 \
	&& ! ls "$HOME"/.config/abuild/*.rsa >/dev/null 2>&1; then
	if su build -c "PACKAGER='$PACKAGER' abuild-keygen -a -n" 2>/dev/null; then
		cp /home/build/.config/abuild/*.rsa.pub /etc/apk/keys/ 2>/dev/null || true
	else
		echo "   (su build indisponível; gerando chave como root)"
		BUILD_AS_ROOT=1
		abuild-keygen -a -n
		cp "$HOME"/.config/abuild/*.rsa.pub /etc/apk/keys/ 2>/dev/null || true
	fi
elif ls "$HOME"/.config/abuild/*.rsa >/dev/null 2>&1; then
	BUILD_AS_ROOT=1
fi

if [ -n "${APORTS_COMMIT:-}" ]; then
	_aports_ref="@ $APORTS_COMMIT (pin)"
else
	_aports_ref="ponta da branch (sem pin)"
fi
echo "==> Aports em $APORTS_DIR ($APORTS_BRANCH, $_aports_ref)"
# Pin (APORTS_COMMIT em config.env): build reproduzivel busca e
# confere ESTE commit, nao a ponta movel da branch. Falha de fetch
# NAO e mais silenciosa: ou e offline assumido
# (IBEX_SKIP_APORTS_FETCH=1, copia local conferida contra o pin)
# ou o build para -- antes, rede fora e erro real eram
# indistinguiveis e a ISO saia com aports de idade incerta.
if [ ! -d "$APORTS_DIR/.git" ]; then
	if [ -d "$APORTS_DIR" ] && [ -n "$(ls -A "$APORTS_DIR" 2>/dev/null)" ]; then
		echo "ERRO: APORTS_DIR '$APORTS_DIR' existe sem .git; recusando clonar por cima." >&2
		echo "Aponte APORTS_DIR para um checkout do aports ou um diretório novo/vazio." >&2
		exit 1
	fi
	if [ -n "${IBEX_SKIP_APORTS_FETCH:-}" ]; then
		echo "ERRO: IBEX_SKIP_APORTS_FETCH=1 mas não há checkout em $APORTS_DIR (offline sem cópia local)." >&2
		exit 1
	fi
	mkdir -p "$(dirname "$APORTS_DIR")"
	git clone --depth=1 --branch "$APORTS_BRANCH" \
		https://gitlab.alpinelinux.org/alpine/aports.git "$APORTS_DIR"
fi
if [ -n "${IBEX_SKIP_APORTS_FETCH:-}" ]; then
	echo "==> IBEX_SKIP_APORTS_FETCH: offline assumido, usando a copia local do aports"
elif [ -n "${APORTS_COMMIT:-}" ]; then
	if ! git -C "$APORTS_DIR" fetch --depth=1 origin "$APORTS_COMMIT"; then
		echo "ERRO: git fetch do commit fixado do aports falhou." >&2
		echo "Sem rede? Assuma o offline explicitamente:" >&2
		echo "  IBEX_SKIP_APORTS_FETCH=1 (copia local, conferida contra o pin)" >&2
		exit 1
	fi
	git -C "$APORTS_DIR" checkout -f FETCH_HEAD
else
	if ! git -C "$APORTS_DIR" fetch --depth=1 origin "$APORTS_BRANCH"; then
		echo "ERRO: git fetch do aports ($APORTS_BRANCH) falhou." >&2
		echo "Sem rede? IBEX_SKIP_APORTS_FETCH=1 usa a copia local." >&2
		exit 1
	fi
	git -C "$APORTS_DIR" checkout -f FETCH_HEAD
fi
if [ -n "${APORTS_COMMIT:-}" ]; then
	_aports_head="$(git -C "$APORTS_DIR" rev-parse HEAD)"
	if [ "$_aports_head" != "$APORTS_COMMIT" ]; then
		echo "ERRO: aports em $_aports_head, pin e $APORTS_COMMIT." >&2
		echo "Atualize o pin em config.env conscientemente ou" >&2
		echo "rode com rede para buscar o commit fixado." >&2
		exit 1
	fi
	echo "==> aports conferido no commit fixado $APORTS_COMMIT"
fi

echo "==> Instalando perfis customizados"
cp profiles/mkimg.*.sh "$APORTS_DIR/scripts/"
cp profiles/genapkovl-*.sh "$APORTS_DIR/scripts/" 2>/dev/null || true
chmod +x "$APORTS_DIR"/scripts/genapkovl-*.sh 2>/dev/null || true

# Netiso: monta o repositório local embutido onde o
# genapkovl-netiso.sh o procura (./netiso-repo a partir de
# $APORTS_DIR/scripts, cwd do mkimage): pacotes próprios de repo/ +
# índice assinado e chaves públicas (builder).
if [ "$PROFILE" = "netiso" ]; then
	echo "==> Montando repositório local embutido da netiso"
	NETISO_REPO="$APORTS_DIR/scripts/netiso-repo"
	rm -rf "$NETISO_REPO"
	mkdir -p "$NETISO_REPO/$ARCH" "$NETISO_REPO/noarch" "$NETISO_REPO/keys"
	cp repo/"$ARCH"/ibex-installer-*.apk "$NETISO_REPO/$ARCH/"
	cp repo/"$ARCH"/ibex-wallpapers-*.apk "$NETISO_REPO/$ARCH/"
	cp repo/"$ARCH"/ibex-desktop-*.apk "$NETISO_REPO/$ARCH/"
	# noarch: o apk procura o arquivo em <repo>/noarch/ (mesma
	# lição do build-local-repo.sh).
	for _apk in "$NETISO_REPO/$ARCH"/*.apk; do
		if tar -xzOf "$_apk" .PKGINFO 2>/dev/null \
			| grep -qx 'arch = noarch'; then
			cp "$_apk" "$NETISO_REPO/noarch/"
		fi
	done
	for _key in "$HOME"/.config/abuild/*.rsa.pub \
			/home/build/.config/abuild/*.rsa.pub; do
		[ -f "$_key" ] && cp "$_key" "$NETISO_REPO/keys/"
	done
	# --keys-dir: build sem root não tem a chave do builder em
	# /etc/apk/keys e o índice recusaria os .apk (UNTRUSTED).
	# O diretório de chaves da própria netiso já reúne a do builder.
	(cd "$NETISO_REPO/$ARCH" && apk --keys-dir "$NETISO_REPO/keys" \
		index -o APKINDEX.tar.gz ./*.apk \
		&& abuild-sign APKINDEX.tar.gz)
	# O genapkovl também aceita o caminho explícito (build como
	# root, sem su); o ./netiso-repo cobre o caminho com su build.
	export IBEX_NETISO_REPO="$NETISO_REPO"
	ls -lh "$NETISO_REPO/$ARCH/"
fi

# Repositório local (nossos pacotes/correções) tem prioridade sobre os
# oficiais: entra primeiro na lista de --repository do mkimage.
LOCAL_REPO_ARG=""
if [ -f "$PWD/repo/$ARCH/APKINDEX.tar.gz" ]; then
	echo "==> Repositório local detectado: repo/$ARCH (prioridade máxima)"
	LOCAL_REPO_ARG="--repository $PWD/repo"
fi

echo "==> Gerando ISO do perfil '$PROFILE'"
# O mkimage roda a partir de $APORTS_DIR/scripts: ele procura o script do
# apkovl (genapkovl-<perfil>.sh) no diretório atual para calcular o
# checksum da seção. Rodando de outro diretório, o checksum falha e o
# cache de seções reaproveita um apkovl antigo sem perceber mudanças.
# Valores já validados pelo check-release-clean.sh (0/1 e 64 hex
# ou vazio): seguros para interpolar no comando via su.
MKIMAGE_CMD="cd $APORTS_DIR/scripts && IBEX_ENABLE_NIX=$IBEX_ENABLE_NIX IBEX_NIX_INSTALLER_SHA256=$IBEX_NIX_INSTALLER_SHA256 IBEX_MEDIA_SERIES=$IBEX_MEDIA_SERIES IBEX_VALIDATED_SERIES=$IBEX_VALIDATED_SERIES IBEX_CHANNEL_URL=$IBEX_CHANNEL_URL sh mkimage.sh \
	--tag $ALPINE_BRANCH \
	--outdir $OUTDIR \
	--workdir $WORKDIR \
	--arch $ARCH \
	$LOCAL_REPO_ARG \
	--repository $REPO_MAIN \
	--repository $REPO_COMMUNITY \
	--profile $PROFILE \
	--hostkeys"

if [ "$(id -u)" = "0" ] && [ "$BUILD_AS_ROOT" = "0" ]; then
	chown -R build:abuild "$PWD" "$OUTDIR" "$WORKDIR" "$APORTS_DIR" 2>/dev/null || true
	su build -c "export TMPDIR=/home/build/tmp && mkdir -p /home/build/tmp && $MKIMAGE_CMD"
else
	# Rodando como root (ex.: chroot via bubblewrap, onde o su não troca
	# de usuário): o mkimage cria o apkroot com "apk add --no-chown", e o
	# apk-tools 3 recusa esse modo (usermode) para root. Pré-criamos o
	# apkroot do jeito normal; o mkimage detecta que ele já existe e pula
	# essa etapa, usando os repositórios que deixamos configurados.
	APKROOT="$WORKDIR/apkroot-$ARCH"
	if [ ! -e "$APKROOT/etc/apk/world" ]; then
		echo "==> Pré-criando apkroot"
		mkdir -p "$APKROOT/etc/apk/cache" "$APKROOT/etc/apk/keys"
		if [ "$(id -u)" = "0" ]; then
			apk --arch "$ARCH" --root "$APKROOT" add --initdb
		else
			apk --usermode --arch "$ARCH" --root "$APKROOT" add --initdb
		fi
	fi
	# O mkimage só escreve repositories/keys quando CRIA o apkroot;
	# com o cache reaproveitado, o repositório local (pacote ibex-installer) e
	# a chave do builder ficavam de fora e o apk dizia "ibex-installer (no such
	# package)" (erro real em 22/12/2026). Reescreve sempre.
	mkdir -p "$APKROOT/etc/apk/keys"
	cp /etc/apk/keys/* "$APKROOT/etc/apk/keys/" 2>/dev/null || true
	# Build sem root: a chave do builder não está em /etc/apk/keys;
	# sem ela no apkroot o mkimage recusa o repo local (UNTRUSTED).
	for _key in "$HOME"/.config/abuild/*.rsa.pub \
			/home/build/.config/abuild/*.rsa.pub; do
		[ -f "$_key" ] && cp "$_key" "$APKROOT/etc/apk/keys/"
	done
	{
		if [ -f "$PWD/repo/$ARCH/APKINDEX.tar.gz" ]; then
			printf '%s\n' "$PWD/repo"
		fi
		printf '%s\n%s\n' "$REPO_MAIN" "$REPO_COMMUNITY"
	} > "$APKROOT/etc/apk/repositories"
	eval "$MKIMAGE_CMD"
fi

# Nome final com a identidade da distro: o mkimage nomeia
# alpine-<perfil>-<versão>_<arch>.iso; a netiso sai como
# ibex-netiso-<data>_<arch>.iso, ou com IBEX_ISO_TAG opcional
# ibex-netiso-<data>-<tag>_<arch>.iso (ex.: -lab323, para a ISO
# de laboratório nunca se confundir com a oficial do mesmo dia).
if [ "$PROFILE" = "netiso" ]; then
	for _iso in "$OUTDIR"/alpine-netiso-*.iso; do
		[ -f "$_iso" ] || continue
		mv "$_iso" "$OUTDIR/ibex-netiso-$(date +%Y%m%d)${IBEX_ISO_TAG:+-$IBEX_ISO_TAG}_$ARCH.iso"
	done
fi

echo "==> ISO gerada:"
ls -lh "$OUTDIR"/*.iso
cd "$OUTDIR" && sha256sum *.iso | tee SHA256SUMS
