# Netiso contínua — série estável validada do Ibex

Modelo aprovado por Wilson em 25/12/2026 (síntese em
`~/workspace/proactivity/sintese-netiso-continua-20261225.md`):
a netiso é um **instalador contínuo**. A mídia embute só o
bootstrap (kernel, initramfs, modloop, instalador, firmwares de
rede e os pacotes próprios) e, com rede, instala sempre a
**série estável validada atual do Ibex** — sem ISO nova a cada
pacote ou correção do Alpine. ISO física nova só por gatilho:
bootstrap/boot/instalador, firmware novo, incompatibilidade ou
janela de validade vencida.

## Resolução de série (uma vez, travada)

No preflight, antes de qualquer passo destrutivo, o instalador
(`backend/src/installer/series.rs` do Ibex Fix) resolve a série nesta
ordem:

1. **Canal controlado do Ibex** — `channel_url` no marcador
   `/etc/ibex-netiso` da mídia (ou `IBEX_CHANNEL_URL` no
   ambiente do serviço): documento `chave=valor` por HTTPS
   (exceção só de laboratório: `http://127.0.0.1[:porta][/path]`
   ou `http://localhost[:porta][/path]`, loopback estrito —
   ver "Laboratório 3.23" abaixo; http público, userinfo e host
   que imita loopback recusam no build e no instalador):

   ```text
   validated_series=v3.25
   snapshot=2026-12-25.1
   nix_channel=26.11
   expires_at=1798761600
   ```

   `validated_series` é obrigatória e precisa ser `vX.Y` —
   `latest-stable`/`edge` são recusados no parse. `snapshot`,
   `nix_channel` e `expires_at` (unix em segundos) são
   opcionais; documento com mais de 16 KiB ou caracteres de
   controle recusa, e `expires_at` vencido é resposta
   antiga/replay e aborta o preflight — quem publicar o canal
   deve usar validade curta e republicar antes de vencer (sem
   `expires_at` não há prova de frescor). O fetch não segue
   redirect para outro protocolo (sem downgrade https→http),
   limita redirects e o tempo total de retry. Chaves futuras
   são ignoradas por
   mídia antiga. A automação do Ibex **só avança o canal depois
   de validar a série nova** (pacotes próprios recompilados,
   fechamento KDE/GNOME, matriz de testes). Canal configurado
   mas inacessível ou inconsistente = **abortar limpo no
   preflight**, sem cair em silêncio para outra série.
2. **Série validada embutida na mídia** — `validated_series=` do
   marcador, gravada no build a partir de `IBEX_VALIDATED_SERIES`
   do `config.env`. É o comportamento atual: ainda não existe
   hospedagem pública do canal escolhida por Wilson, e nenhuma
   URL é inventada (`IBEX_CHANNEL_URL` vazio por padrão).
3. **Fallback documentado** — mídia antiga sem os campos novos
   usa a série de fallback do instalador (v3.25 hoje), que é
   também a base do build reproduzível/offline (pins no
   `config.env`: versão, branch e `APORTS_COMMIT`).

Resolvida, a série explícita é **travada em todas as URLs**:
repositórios da instalação, sonda de índices, simulação de
fechamento e o `/etc/apk/repositories` do sistema instalado
usam `.../vX.Y/main` + `.../vX.Y/community` da mesma série.
**Nunca híbrido**: qualquer repositório online com outra série,
com `latest-stable`/`edge` ou sem série declarada recusa a
instalação antes de apagar o disco. O sistema instalado não
troca de série sozinho — transição de série é controlada.

## Janela de validade da mídia

O bootstrap embutido envelhece (kernel/firmwares/instalador da
mídia). A mídia declara a própria série em `media_series=` do
marcador e pode instalar série validada **até 2 séries à
frente**. Mais velha que isso, o instalador recusa com mensagem
em PT/EN/ES (idioma da interface) pedindo mídia nova — antes de
apagar o disco. Canal atrás da mídia (validada anterior à da
mídia) é inconsistência e também recusa: nunca downgrade mudo.

## Mirror fora / índice inconsistente

Antes de particionar, o preflight sonda o `APKINDEX.tar.gz` de
main e community **da série travada** e exige resposta
consistente (HTTP 200 com tamanho válido ou etag; índice
vazio recusa mesmo com etag). Mirror fora, índice
inconsistente ou fechamento de pacotes que não resolve abortam
limpo com o disco intacto. O snapshot dos índices (tamanho,
etag, data) fica registrado.

## Registro no destino e no log

- `/etc/ibex-release` no sistema instalado: `IBEX_ALPINE_SERIES`,
  `IBEX_MEDIA_SERIES`, `IBEX_CHANNEL_SOURCE` (`canal`/`embutido`),
  `IBEX_SNAPSHOT`, `IBEX_INDEX_SNAPSHOT`, `IBEX_NIX_CHANNEL`.
- Resumo da instalação (`/var/log/ibex/resumo-da-instalacao.txt`,
  via `ibex-logs`) e log do job trazem série resolvida, fonte e
  snapshot.
- `/etc/os-release` nomeia a base com a série resolvida.
- `GET /api/installer/status` expõe `media_series`,
  `validated_series`, `channel_configured`,
  `media_window_series` e `nix_channel`.

## Nix/Home Manager e Flatpak

Terceiros opcionais seguem a mesma filosofia: Nix e Home Manager
sempre na última estável do canal — **26.11** hoje, fonte única
`NIX_CHANNEL_PIN` no backend (helper e manifestos espelham). Se
o canal do Ibex publicar `nix_channel` diferente do pin auditado
da mídia e o Nix estiver ativado, o preflight recusa pedindo
mídia nova (ou desligar o Nix): instalar canal velho violaria a
regra. O **contrato de hash** do instalador do Nix não muda:
`IBEX_ENABLE_NIX=1` + `IBEX_NIX_INSTALLER_SHA256` válido no
`config.env`, falha fechada, nenhum hash inventado. Flatpak/
Flathub segue opt-in validado contra a base atual.

## `config.env` depois do modelo

A série não é mais cravada como única verdade:

- `ALPINE_VERSION`/`ALPINE_BRANCH`/`APORTS_BRANCH`: série do
  **bootstrap** da mídia e do build reproduzível/offline
  (`media_series`). Sobrescrevíveis pelo ambiente para
  laboratório (defaults oficiais 3.25 inalterados); a
  sobrescrita precisa ser coerente em conjunto — versão
  `X.Y.Z`, branch `vX.Y` e aports `X.Y-stable` da **mesma**
  série.
- `APORTS_COMMIT`: pin do aports, **só default** da série
  oficial. `APORTS_COMMIT=` (vazio explícito) desliga o pin e
  usa a ponta da branch — obrigatório ao parametrizar outra
  série, porque o commit pinado é da série oficial.
- `IBEX_VALIDATED_SERIES`: série validada embutida (fallback sem
  canal), sempre entre a série da mídia e mídia+2.
- `IBEX_CHANNEL_URL`: canal controlado (vazio até existir
  hospedagem escolhida por Wilson; http só loopback estrito de
  laboratório).
- `REPO_MAIN`/`REPO_COMMUNITY`: derivados de `ALPINE_BRANCH`,
  só para o build do bootstrap.

`scripts/check-release-clean.sh` valida a coerência completa
(versão/branch/aports/repos, janela da validada embutida, canal
https ou loopback estrito ou vazio, pin fora da série oficial) e
o marcador gravado pelo `genapkovl-netiso.sh` — que aplica a
mesma regra de canal/série, sincronizada com o
`valid_channel_url` do Ibex Fix — antes de qualquer ISO. O
`build-iso.sh` aceita `APORTS_DIR`/`OUTDIR`/`WORKDIR` pelo
ambiente e grava um stamp (branch + repos) no workdir:
reaproveitar cache de outra série, ou cache legado sem stamp,
recusa em vez de gerar bootstrap híbrido. `IBEX_ISO_TAG`
opcional entra no nome final da netiso
(`ibex-netiso-<data>-<tag>_<arch>.iso`).

## Laboratório 3.23 (mídia antiga de propósito)

Prova final do modelo: gerar uma netiso com bootstrap **3.23**
(2 séries atrás da validada atual) e conferir que ela instala
a série validada do canal — ou recusa com segurança. O alvo
encapsula todo o ambiente, sem tocar nos defaults oficiais e
**sem hospedagem pública**:

```sh
make netiso-lab-323 IBEX_INSTALLER_SRC=/caminho/do/ibex-installer
# patch da série avançou? reconfirme e ajuste a variável:
make netiso-lab-323 NETISO_LAB323_ALPINE_VERSION=3.23.<patch>
```

Como a netiso oficial, o alvo chama o `build-iso.sh` direto e
espera ambiente Alpine de build (host/container/chroot já
Alpine); o caminho `iso-chroot` não propaga o ambiente lab.
Ambiente do alvo: `ALPINE_VERSION` da variável acima (default
`3.23.8` — **reconfirmar o patch vigente da série 3.23 antes
de buildar**; a coerência exigida é de série), `ALPINE_BRANCH=v3.23`,
`APORTS_BRANCH=3.23-stable`, `APORTS_COMMIT=` (sem pin),
`IBEX_VALIDATED_SERIES=v3.23` (embutida = a própria série),
`IBEX_CHANNEL_URL=http://127.0.0.1:18080/canal.txt`,
`IBEX_ISO_TAG=lab323` e `out-lab323/` + `work-lab323/` +
`aports-lab323/` separados dos oficiais. Pré-requisitos iguais
aos da netiso oficial (pacotes próprios em `repo/` via
`make installer-package` etc. — atenção: eles foram compilados
contra a série oficial; se o bootstrap 3.23 recusar algum por
biblioteca, recompilar contra 3.23 faz parte da prova, não é
atalho escondido).

O canal lab é um arquivo servido **dentro** do ambiente de
teste: `127.0.0.1` no marcador é o loopback da própria VM, não
o do host — sirva o `canal.txt` no guest (console de resgate)
ou encaminhe a porta 18080 para dentro dele. Conteúdo da prova
principal:

```text
validated_series=v3.25
```

Matriz mínima da prova (VM, depois hardware): canal `v3.25`
instala v3.25 com mídia v3.23 (distância 2, no limite); canal
`v3.26` recusa por janela (distância 3) antes de apagar o
disco; canal fora do ar/inválido aborta limpo no preflight;
sem servidor no loopback, **não** cai em silêncio para a
embutida — canal configurado e inacessível aborta (para provar
o fallback embutido v3.23, gere mídia sem canal ou aponte o
canal para um documento `validated_series=v3.23`).

## O que ainda não está provado

- Hospedagem do canal (decisão de Wilson) e automação que avança
  `validated_series` após validar série nova.
- Prova de resiliência com a netiso antiga de laboratório
  (`make netiso-lab-323`, acima): a parametrização e as
  validações estão nos fontes, mas nenhuma ISO lab foi gerada
  nem provada em VM/hardware nesta rodada — é a prova final do
  modelo.
- Assinatura do documento do canal (hoje: TLS + validação de
  formato + janela + índices/pacotes assinados do apk). Se o
  canal ganhar hospedagem própria, avaliar assinatura.
- Nenhuma ISO nova foi gerada nesta rodada; a prova em hardware
  segue com a ISO vigente.
