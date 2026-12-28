# Matriz de interrupção da instalação (checkpoints 1–5)

O que acontece se a instalação do Ibex for interrompida em cada
fase — queda de energia, reboot, backend morto, rede caída —, qual
é a recuperação suportada e que prova fecha cada caso.

**Este documento é a matriz/plano, não é prova.** Nenhum checkpoint
aqui está marcado como provado: cada linha só vira PROVADO quando
executada e registrada como evidência no `MANIFESTO.txt` da entrega
(ver `docs/manifesto-evidencias.md`), com ambiente, comando,
pré-condições, esperado e o que não foi provado. Até lá, a
classificação de toda a matriz é **NÃO TESTADO** em VM e em
hardware real.

## Princípios

- **Sem retomada automática.** Job de instalação interrompido volta
  como `interrupted`, com checkpoint/log, e não continua de onde
  parou. Isso é comportamento conhecido do instalador, não defeito
  a esconder.
- **Recuperação suportada é reformatar do zero.** Do checkpoint 2
  em diante, o destino está parcial por definição: a recuperação é
  começar a instalação de novo, apagando/reformatando o destino
  inteiro. Não existe "aproveitar o sistema parcial", "só terminar
  a configuração" nem "só reinstalar o bootloader" como caminho
  suportado — quem fizer isso por conta própria está fora da
  matriz, e o resultado é NÃO TESTADO até prova completa.
- **Dados antigos morrem no checkpoint 2.** Backup é pré-condição
  da instalação, não da recuperação. Interrupção depois do
  checkpoint 2 não devolve dado nenhum.
- **Bootar uma vez não é instalação provada.** Sistema parcial pode
  até subir; sem a prova do checkpoint 5 (bootloader + login sem a
  mídia), ele continua sendo parcial.
- **Disco de destino só com nome e sobrenome.** Em teste de
  hardware físico, o destino é nomeado por Wilson por modelo +
  tamanho antes de qualquer interrupção provocada; disco errado
  fora da matriz.

## Os checkpoints

| # | Checkpoint | O que já aconteceu no destino |
|---|---|---|
| 1 | Preflight e escolhas (boas-vindas, rede, idioma/teclado, desktop, conta, terceiros, armazenamento, revisar — antes da confirmação destrutiva) | Nada. Disco intacto. |
| 2 | Particionamento e formatação (tabela de partições, ESP, swap, filesystem, LUKS se escolhido) | Ponto sem retorno: dados antigos apagados, estrutura nova parcial ou completa, sistema ainda não existe. |
| 3 | Instalação do sistema (pacotes base + desktop no destino, via rede na netiso) | Sistema parcial: arquivos presentes sem garantia de conjunto completo/coerente. |
| 4 | Configuração do destino (usuário, hostname, serviços OpenRC, rede, terceiros opt-in Nix/Flatpak quando ativados, fallback de primeiro boot) | Sistema quase inteiro, mas configuração parcial: pode faltar usuário, serviço, som, rede ou terceiro. |
| 5 | Bootloader e verificação final (GRUB UEFI/BIOS, entrada de boot, `verify`, tela de conclusão/reiniciar) | Sistema instalado; falta provar que boota sozinho, sem a mídia, até o login. |

## Matriz

| Checkpoint da interrupção | Estado provável | Recuperação suportada | Prova que fecha |
|---|---|---|---|
| **1 — antes de tocar o disco** (energia, fechar instalador, rede cai no preflight) | Disco intacto; nenhuma escrita no destino. Na netiso, sem rede o instalador nem avança. | Reabrir o instalador e começar de novo. Nada a desfazer. | Reabrir e concluir uma instalação normal no mesmo disco; conferir que partições/dados pré-existentes estavam intactos antes dela. |
| **2 — durante particionamento/formatação** | Tabela de partições e/ou filesystems parciais; dados antigos já perdidos; destino não bootável. LUKS interrompido = volume ilegível sem a senha/estrutura completa. | **Reformatar do zero**: nova instalação apagando o disco inteiro. Não tentar montar/recuperar o parcial. | Instalação completa do zero no mesmo disco até o login; em VM, repetir com ext4 e com LUKS. |
| **3 — durante a instalação de pacotes** (rede cai no meio do download é o caso típico da netiso) | Sistema parcial e incoerente; pacote pela metade não é sistema. Destino não é confiável nem como "quase pronto". | **Reformatar do zero** com rede estável. Não retomar download nem completar pacote na mão como caminho suportado. | Instalação completa do zero até o login; registrar no log onde a interrupção caiu (checkpoint) e que o job voltou `interrupted`, sem retomada. |
| **4 — durante a configuração** (usuário/serviços/terceiros) | Sistema presente, configuração parcial: pode bootar sem usuário válido, sem rede/som, ou com terceiro (Nix/Flatpak) pela metade e fallback de primeiro boot pendente. | **Reformatar do zero.** Configuração parcial é o estado mais enganoso: parece pronto e falha no uso. | Instalação completa do zero até o login, com os terceiros no mesmo estado (ligado/desligado) do caso interrompido; se o fallback de primeiro boot existir no caminho normal, provar que ele conclui e se desliga. |
| **5 — durante bootloader/verify** | Sistema instalado, boot incerto: entrada EFI ausente/duplicada, GRUB sem configuração completa, MBR sem código de boot (BIOS) ou `verify` não concluído. Pode bootar pela mídia e não pelo disco. | **Reformatar do zero** como caminho suportado. Reinstalar só o bootloader é diagnóstico de bancada, não recuperação: se for feito, o sistema resultante exige a prova completa abaixo e entra como NÃO TESTADO até lá. | Prova de bootloader completa (abaixo) numa instalação do zero, sem a mídia conectada. |

Interrupções transversais valem para qualquer checkpoint ≥ 2:
queda de energia e reboot forçado têm a mesma recuperação
(reformatar do zero); backend morto com a máquina ligada idem —
o job volta `interrupted` e a resposta é recomeçar, não retomar.

## Prova de bootloader (checkpoint 5)

Só fecha com boot real a partir do disco, **sem pendrive/mídia
conectados**, até a tela de login do ambiente escolhido:

- **UEFI**: ESP em FAT32 presente; arquivo do GRUB na ESP;
  entrada de boot registrada no firmware (`efibootmgr -v` no
  sistema instalado ou lista de boot do firmware mostrando a
  entrada); menu do GRUB aparece; sistema sobe; login funciona.
  Secure Boot segue desativado (ISO ainda não assinada —
  `docs/secure-boot-e-microcode.md`); provar com Secure Boot
  ligado é outro caso, hoje NÃO TESTADO/não suportado.
- **BIOS legacy**: código de boot no MBR, partição de boot ativa,
  GRUB carrega sem mídia, sistema sobe até o login.
- **LUKS** (quando escolhido): prompt de senha no boot, senha
  certa destrava, sistema sobe até o login.
- **Instalar ao lado** (quando escolhido): o outro sistema
  continua bootável pelo menu/firmware depois da instalação.
- Repetir o boot uma segunda vez (reboot a partir do sistema
  instalado) para descartar entrada que só funcionou uma vez.

Evidência mínima no manifesto: ambiente (VM KVM UEFI/BIOS ou
hardware nomeado), artefato (ISO com hash externo), comando/roteiro
da interrupção provocada, esperado, classificação e o que não foi
provado (ex.: provado em VM UEFI ≠ provado em hardware real;
provado ext4 ≠ provado LUKS/Btrfs/F2FS).

## Roteiro de teste da matriz

Para cada checkpoint 1–5, em VM primeiro e hardware real depois
(destino nomeado por Wilson):

1. Começar a instalação e interromper no checkpoint (desligar a
   VM/máquina, matar o backend ou cortar a rede, conforme o caso).
2. Registrar: checkpoint/log do job (`interrupted`), estado do
   disco, o que a tela mostrou ao reabrir.
3. Executar a recuperação da matriz (reabrir no 1; reformatar do
   zero do 2 em diante) e concluir até o login, com a prova de
   bootloader no fechamento.
4. Registrar cada caso como evidência no manifesto da entrega,
   PROVADO só com o passo 3 completo; interrupção provocada sem
   recuperação concluída é, no máximo, SIMULADO/NÃO TESTADO.

## Fora do escopo aqui

- Retomada de instalação parcial como recurso: não existe hoje;
  criar é decisão de produto (Wilson/Manus) e mudança de
  backend/frontend, fora deste documento.
- Recuperação de dados de disco já formatado: não é caminho
  suportado nem promessa do instalador.
- Este documento não altera o instalador; ele define o
  comportamento esperado e a prova exigida quando a matriz for
  executada.
