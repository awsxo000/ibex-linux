# Manifesto de evidências e fechamento de ZIP

Regra de entrega entre Muse, Wilson e Manus: **todo ZIP leva um
`MANIFESTO.txt` na raiz**. Sem manifesto, o ZIP não é entrega — é só
um monte de arquivo. A ferramenta é
`scripts/manifesto-evidencias.py` (só biblioteca padrão do Python);
os testes locais são `scripts/test-manifesto-evidencias.py`.

Por que a ferramenta mora em `scripts/` da distro e não no Ibex Fix: o
ZIP de troca mistura fontes da distro, fontes do Ibex Fix, capturas e
relatórios. Ela é da entrega, não do instalador — e não toca backend
nem frontend.

## Ordem de fechamento (obrigatória)

1. **Relatório final** pronto dentro da pasta de staging (a pasta
   que vai virar o ZIP, montada de propósito, sem `.git`).
2. **Manifesto**: gerar o `MANIFESTO.txt` na raiz do staging.
3. **ZIP**: fechar com a ferramenta, que reverifica a árvore
   inteira antes e confere o ZIP por dentro depois.
4. **Anúncio externo**: fora do ZIP (documento de troca, mensagem),
   publicar o SHA-256 do ZIP e o SHA-256 do `MANIFESTO.txt`.

Se qualquer arquivo mudar depois do passo 2 — inclusive o
relatório —, o hash não fecha, o `fechar-zip` barra e **nada é
anunciado**: volta-se ao passo 1/2 e fecha-se um ZIP novo. Anúncio
antigo nunca vale para ZIP novo, mesmo com o mesmo nome.

## O que o manifesto não contém

O manifesto **não contém o hash dele próprio nem o do ZIP**.
Auto-referência é impossível: escrever o hash dentro do arquivo
muda o arquivo e invalida o hash; e o ZIP só existe depois do
manifesto. Esses dois hashes só existem no anúncio externo
(passo 4). A ferramenta recusa manifesto que tente embuti-los e
recusa listar `MANIFESTO.txt` na seção mecânica.

## Estrutura do MANIFESTO.txt

- **Topo**: título, artefato, fontes, relatório final (caminho
  relativo dentro do ZIP), **substituído** (o que esta entrega
  substitui — ZIP/relatório anterior, ou `nenhum` explícito),
  data de geração, ordem de fechamento e a nota de
  auto-referência.
- **`[EVIDENCIAS]`**: uma ou mais evidências, cada uma com
  **artefato, fontes, ambiente, comando, pré-condições, esperado,
  classificação** e **o que não foi provado**. Campo vazio é
  inválido; "não provado" se escreve mesmo quando a classificação
  é PROVADO (o limite da prova faz parte da prova).
- **`[HASHES-EXTERNOS]`**: arquivos que **não** estão no ZIP (por
  exemplo uma ISO que ficou na máquina de build): nome, SHA-256 e
  origem, em formato próprio, separados da seção mecânica para
  ninguém rodar `sha256sum -c` neles por engano. Sem arquivo
  externo, escreve-se `nenhum` — seção vazia é inválida.
- **`[SHA256SUM-C]`**: a seção mecânica, uma linha por arquivo do
  ZIP (menos o próprio manifesto), no formato exato do
  `sha256sum`: `<sha256><dois espaços><caminho relativo>`.
  Caminhos relativos à raiz do ZIP, únicos, ordenados, sem `..`,
  sem caminho absoluto, sem symlink. **Seção mecânica vazia é
  inválida**: ZIP só com manifesto não prova nada.
- **`[FIM]`**: nada depois dele.

### Classificações

- **PROVADO** — executado de verdade no ambiente declarado, com o
  resultado esperado observado (log, saída, boot, login). Captura
  de tela sozinha não é prova operacional.
- **SIMULADO** — resultado de simulação, mock ou harness que não
  executa o caminho real completo (ex.: jsdom não prova leitor de
  tela; simulação de pacotes não prova instalação).
- **NÃO TESTADO** — declarado como pendente, com o que falta no
  campo "não provado". Escrever NÃO TESTADO é correto; omitir a
  evidência para parecer completo, não.

## Uso

Meta da entrega em JSON (fora ou dentro do staging; se dentro, ela
entra no ZIP e na seção mecânica como qualquer arquivo):

```json
{
  "titulo": "Fontes v8 + capturas do clean paginado",
  "artefato": "fontes distro+Ibex Fix e capturas 1024x768",
  "fontes": "alpine-distro scripts/docs + ibex-installer (checkout atual)",
  "relatorio_final": "relatorio.md",
  "substituido": "ZIP de fontes v7 (anúncio anterior não vale)",
  "evidencias": [
    {
      "nome": "instalação KDE ext4 em VM",
      "artefato": "ibex-netiso-AAAAMMDD_x86_64.iso",
      "fontes": "fontes deste ZIP",
      "ambiente": "KVM UEFI na AlpineX",
      "comando": "scripts/simulacoes.py (cenário kde-ext4)",
      "pre_condicoes": ["rede no guest", "disco virtual vazio"],
      "esperado": "instala, reinicia e chega ao login",
      "classificacao": "PROVADO",
      "nao_provado": "hardware real; BIOS legacy"
    }
  ],
  "hashes_externos": [
    {
      "nome": "ibex-netiso-AAAAMMDD_x86_64.iso",
      "sha256": "<64 hex minúsculos>",
      "origem": "AlpineX, fora do ZIP"
    }
  ]
}
```

```sh
# 1) relatório final já dentro de staging/
# 2) manifesto
python3 scripts/manifesto-evidencias.py gerar \
    --raiz staging --meta meta.json
# 3) ZIP (verifica antes, confere por dentro, imprime o anúncio)
python3 scripts/manifesto-evidencias.py fechar-zip \
    --raiz staging --zip entrega.zip --anuncio anuncio.txt
# 4) publicar anuncio.txt FORA do ZIP (documento de troca/mensagem)
```

Quem recebe confere sem confiar:

```sh
python3 scripts/manifesto-evidencias.py verificar-zip --zip entrega.zip
# ou, extraindo: verificar --raiz pasta-extraida
# ou, na mão: extrair a seção [SHA256SUM-C] e rodar sha256sum -c nela
```

Toda verificação imprime linha `OK`/`FAILED` por arquivo e fecha
com `TOTAL: n OK: x FAILED: y`. Arquivo extra fora do manifesto,
arquivo ausente e hash divergente contam como `FAILED`; código de
saída diferente de zero se qualquer um falhar. O `verificar-zip`
também reimprime o anúncio externo, para conferir contra o que foi
publicado fora.

## Regras que a ferramenta impõe

- Relatório final ausente/vazio ou fora da seção mecânica: recusa.
- Manifesto mais velho que o relatório final: `fechar-zip` recusa
  (ordem violada). `--sem-conferir-ordem-temporal` existe só para
  reempacotar extração com timestamps preservados.
- ZIP ou anúncio dentro da pasta empacotada: recusa.
- Sobrescrever manifesto/ZIP/anúncio só com `--sobrescrever`
  explícito — e aí o anúncio anterior deixa de valer.
- Symlink, arquivo especial, `.git` no staging, caminho duplicado,
  absoluto ou com `..`: recusa.
- Classificação fora de PROVADO/SIMULADO/NÃO TESTADO, evidência
  sem campo, hash externo malformado ou duplicando arquivo do ZIP:
  recusa.

## Estado desta implementação

- Script e testes locais em diretório temporário: **PROVADO**
  (18/18 em 26/12/2026, incluindo `sha256sum -c` real sobre a
  seção mecânica, adulteração de arquivo/ZIP, seção vazia, ordem
  relatório→manifesto→ZIP e anúncio externo).
- Uso numa entrega real ao Manus: **NÃO TESTADO** até a próxima
  rodada fechar um ZIP com esta ferramenta e o anúncio externo
  ser conferido do outro lado.
