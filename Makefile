.PHONY: iso installer-iso netiso-iso netiso-lab-323 installer-package wallpapers-package desktop-package check-ibex-installer check-desktop-sync check-release require-installer-src iso-chroot test clean

# O instalador (Ibex Fix) vive em repositório próprio
# (github.com/awsxo000/ibex-installer). Clone os dois lado a lado e o padrão
# ../ibex-installer funciona; fora disso, aponte IBEX_INSTALLER_SRC para o checkout.
IBEX_INSTALLER_SRC ?= $(CURDIR)/../ibex-installer

# Build dentro de um ambiente Alpine (host/container/chroot já Alpine)
# Perfil padrão vem de config.env; sobrescreva com PROFILE=<perfil>.
iso:
	sh scripts/build-iso.sh

# Contrato de release (Fase 0A, 25/12/2026): gerar ISO com o
# instalador exige o checkout do Ibex Fix acessível via IBEX_INSTALLER_SRC —
# sem ele, frescura/documentação/allowlist não são conferidas e a
# ISO NÃO é gerada. Auditoria isolada continua permissiva:
# "make check-release" sem IBEX_INSTALLER_SRC só avisa e confere a distro.
require-installer-src:
	@if [ -z "$(IBEX_INSTALLER_SRC)" ] || [ ! -d "$(IBEX_INSTALLER_SRC)" ] \
		|| [ ! -f "$(IBEX_INSTALLER_SRC)/docs/MODULOS.md" ] \
		|| [ ! -f "$(IBEX_INSTALLER_SRC)/modules/nix-home-manager.toml" ] \
		|| [ ! -f "$(IBEX_INSTALLER_SRC)/frontend/index.html" ] \
		|| [ ! -f "$(IBEX_INSTALLER_SRC)/backend/src/helper.rs" ]; then \
		echo "ERRO: IBEX_INSTALLER_SRC obrigatório para gerar ISO do instalador/netiso." >&2; \
		echo "  IBEX_INSTALLER_SRC='$(IBEX_INSTALLER_SRC)' não é um checkout completo do Ibex Fix" >&2; \
		echo "  (esperado: backend/, frontend/, modules/ e docs/MODULOS.md)." >&2; \
		echo "  Aponte para o checkout e tente de novo, por exemplo:" >&2; \
		echo "    make netiso-iso IBEX_INSTALLER_SRC=/caminho/do/ibex-installer" >&2; \
		echo "  Sem gerar ISO, a auditoria isolada é: make check-release" >&2; \
		exit 1; \
	fi

# ISO instaladora direta (sem live KDE): boota no Ibex Fix instalador.
# Pré-requisito: pacote ibex-installer no repositório local (make installer-package).
installer-iso: require-installer-src check-ibex-installer check-release
	PROFILE=installer IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 IBEX_INSTALLER_SRC="$(IBEX_INSTALLER_SRC)" sh scripts/build-iso.sh

# ISO netiso: instalador mínimo que baixa o sistema (KDE/GNOME)
# durante a instalação — rede obrigatória. Embute só o repo local
# pequeno (ibex-installer, wallpapers, meta desktop). Pré-requisitos:
# make installer-package,
# make wallpapers-package e make desktop-package.
# Desenho/tamanho: docs/netiso.md.
netiso-iso: require-installer-src check-ibex-installer check-release
	PROFILE=netiso IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 IBEX_INSTALLER_SRC="$(IBEX_INSTALLER_SRC)" sh scripts/build-iso.sh

# Netiso de LABORATÓRIO 3.23 (prova da netiso contínua,
# docs/netiso-continua.md): mídia antiga de propósito — bootstrap
# 3.23, série validada EMBUTIDA v3.23 e canal servido só em
# loopback (http://127.0.0.1:18080/canal.txt, dentro da VM/host
# de teste; NENHUMA hospedagem pública). O canal lab publica
# validated_series=v3.25 para provar que mídia 2 séries atrás
# instala a série validada atual. Defaults oficiais (3.25 + pin
# do aports) NÃO mudam: tudo aqui é ambiente do alvo, com
# APORTS_COMMIT= vazio (ponta da 3.23-stable; o pin default é da
# série oficial), out/work/aports separados dos oficiais e tag
# lab323 no nome final. Reconfirme o patch vigente da série
# 3.23 antes de buildar e ajuste a variável se tiver avançado:
#   make netiso-lab-323 NETISO_LAB323_ALPINE_VERSION=3.23.<patch>
NETISO_LAB323_ALPINE_VERSION ?= 3.23.8
NETISO_LAB323_ENV = PROFILE=netiso \
	ALPINE_VERSION="$(NETISO_LAB323_ALPINE_VERSION)" \
	ALPINE_BRANCH=v3.23 \
	APORTS_BRANCH=3.23-stable \
	APORTS_COMMIT= \
	IBEX_MEDIA_SERIES=v3.23 \
	IBEX_VALIDATED_SERIES=v3.23 \
	IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt \
	IBEX_ISO_TAG=lab323 \
	OUTDIR="$(CURDIR)/out-lab323" \
	WORKDIR="$(CURDIR)/work-lab323" \
	APORTS_DIR="$(CURDIR)/aports-lab323" \
	IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 \
	IBEX_INSTALLER_SRC="$(IBEX_INSTALLER_SRC)"
netiso-lab-323: require-installer-src check-ibex-installer
	$(NETISO_LAB323_ENV) sh scripts/check-release-clean.sh
	$(NETISO_LAB323_ENV) sh scripts/build-iso.sh

# Frescura do tarball do Ibex Fix vs checkout (IBEX_INSTALLER_SRC): falha se o
# instalador mudou e o pacote nao foi regenerado. Sem checkout
# acessivel, avisa sem falhar (IBEX_REQUIRE_IBEX_INSTALLER_SRC=1 exige).
check-ibex-installer:
	IBEX_REQUIRE_IBEX_INSTALLER_SRC="$(IBEX_REQUIRE_IBEX_INSTALLER_SRC)" IBEX_INSTALLER_SRC="$(IBEX_INSTALLER_SRC)" sh scripts/check-installer-fresh.sh

# Higiene/contrato de release: sem artefatos gerados (__pycache__,
# *.pyc, backend/target, backend/run, logs), docs/MODULOS.md
# presente no Ibex Fix e hash do instalador Nix válido (build falha
# com IBEX_ENABLE_NIX=1 sem hash auditado em config.env).
# Isolado, sem IBEX_INSTALLER_SRC acessível, avisa e confere só a distro
# (auditoria); nos alvos de ISO o require-installer-src barra antes.
check-release:
	IBEX_REQUIRE_IBEX_INSTALLER_SRC="$(IBEX_REQUIRE_IBEX_INSTALLER_SRC)" IBEX_INSTALLER_SRC="$(IBEX_INSTALLER_SRC)" sh scripts/check-release-clean.sh

# packages/kde-plasma.txt x depends do ibex-desktop: mesmo conjunto.
check-desktop-sync:
	sh scripts/check-desktop-sync.sh

# Meta-pacote desktop (KDE) no repositório local repo/.
# Pré-requisito da netiso (vai embutido no repo local da ISO).
desktop-package: check-desktop-sync
	sh scripts/build-local-repo.sh ibex-desktop
	@echo "Pacote ibex-desktop publicado em repo/. Agora: make netiso-iso"

# Empacota o Ibex Fix como .apk no repositório local repo/.
# Uso: make installer-package IBEX_INSTALLER_SRC=/caminho/do/checkout-do-ibex-installer
# O checkout precisa do binário compilado (rode "make build" no
# Ibex Fix antes). Gera packages-src/ibex-installer/ibex-installer-src.tar.gz a partir do
# checkout, atualiza os checksums e compila com abuild.
# Roda dentro de um ambiente Alpine com abuild configurado (mesma
# exigência de scripts/build-local-repo.sh).
installer-package:
	@if [ -z "$(IBEX_INSTALLER_SRC)" ]; then \
		echo "ERRO: informe o checkout do Ibex Fix:"; \
		echo "  make installer-package IBEX_INSTALLER_SRC=/caminho/do/ibex-installer"; \
		exit 1; \
	fi
	@if [ ! -x "$(IBEX_INSTALLER_SRC)/bin/ibex-installer" ]; then \
		echo "ERRO: $(IBEX_INSTALLER_SRC)/bin/ibex-installer não existe ou não é executável."; \
		echo "Compile antes, no checkout do Ibex Fix:  make build"; \
		exit 1; \
	fi
	@if [ ! -f "$(IBEX_INSTALLER_SRC)/modules/nix-home-manager/home.nix.tpl" ]; then \
		echo "ERRO: $(IBEX_INSTALLER_SRC)/modules/nix-home-manager/home.nix.tpl não existe."; \
		echo "O backend embute esse template (include_str!) e o instalador o copia"; \
		echo "para o destino; aponte IBEX_INSTALLER_SRC para a raiz completa do Ibex Fix"; \
		echo "(backend/, frontend/ e modules/ lado a lado)."; \
		exit 1; \
	fi
	rm -rf packages-src/ibex-installer/ibex-installer-src
	mkdir -p packages-src/ibex-installer/ibex-installer-src/bin
	cp "$(IBEX_INSTALLER_SRC)/bin/ibex-installer" packages-src/ibex-installer/ibex-installer-src/bin/
	cp -R "$(IBEX_INSTALLER_SRC)/modules" "$(IBEX_INSTALLER_SRC)/frontend" \
		packages-src/ibex-installer/ibex-installer-src/
	@test -f packages-src/ibex-installer/ibex-installer-src/modules/nix-home-manager/home.nix.tpl \
		|| { echo "ERRO: template home.nix.tpl não entrou no staging do pacote ibex-installer"; exit 1; }
	@test -f packages-src/ibex-installer/ibex-installer-src/frontend/index.html \
		|| { echo "ERRO: frontend/index.html não entrou no staging do pacote ibex-installer"; exit 1; }
	@ls packages-src/ibex-installer/ibex-installer-src/modules/*.toml >/dev/null 2>&1 \
		|| { echo "ERRO: nenhum manifesto modules/*.toml no staging do pacote ibex-installer"; exit 1; }
	cp "$(IBEX_INSTALLER_SRC)/install-helper.sh" "$(IBEX_INSTALLER_SRC)/LICENSE" \
		packages-src/ibex-installer/ibex-installer-src/
	# --owner/--group 0: sem isso o tarball carrega o gid do host
	# (ex.: nogroup) e o abuild falha no unpack em chroot/bwrap.
	# Deterministico (--sort=name/--mtime fixo/gzip -n): mesmo
	# conteudo = mesmo tarball = mesmo hash (frescura/checksums).
	tar --owner=0 --group=0 --numeric-owner --sort=name \
		--mtime='@0' -cf - -C packages-src/ibex-installer ibex-installer-src \
		| gzip -n > packages-src/ibex-installer/ibex-installer-src.tar.gz
	sha256sum packages-src/ibex-installer/ibex-installer-src.tar.gz
	rm -rf packages-src/ibex-installer/ibex-installer-src
	cd packages-src/ibex-installer && $${ABUILD:-abuild} checksum
	sh scripts/build-local-repo.sh ibex-installer
	@echo "Pacote ibex-installer publicado em repo/. Agora: make installer-iso"

# Empacota os wallpapers/identidade do Ibex Linux como .apk no
# repositório local repo/. Pré-requisito dos perfis kde e installer
# (ibex-wallpapers não está nos repos oficiais).
# Roda dentro de um ambiente Alpine com abuild configurado (mesma
# exigência de scripts/build-local-repo.sh).
wallpapers-package:
	sh scripts/build-local-repo.sh ibex-wallpapers
	@echo "Pacote ibex-wallpapers publicado em repo/. Agora: make iso (live KDE) ou make installer-iso"

# Build a partir de qualquer Linux com root, via chroot do minirootfs
iso-chroot:
	bash scripts/build-in-chroot.sh

# Testa a ISO mais recente no QEMU
test:
	sh scripts/test-qemu.sh

clean:
	rm -rf work aports work-lab323 aports-lab323 build/rootfs
