#!/usr/bin/env python3
# Manifesto de evidências + fechamento de ZIP de entrega (Ibex/Manus).
#
# Por que mora em scripts/ da DISTRO e não no Ibex Fix: o ZIP de troca
# mistura fontes da distro, fontes do Ibex Fix, capturas e relatórios;
# a ferramenta é da entrega, não do instalador. Não toca backend
# nem frontend.
#
# Protocolo (docs/manifesto-evidencias.md):
#   1. relatório final pronto dentro da pasta de staging;
#   2. gerar MANIFESTO.txt na raiz dessa pasta (este script);
#   3. fechar o ZIP (este script, que reverifica tudo antes);
#   4. anúncio EXTERNO com SHA-256 do ZIP e do MANIFESTO.txt.
# O manifesto nunca contém o hash dele próprio nem o do ZIP
# (auto-referência impossível): esses dois hashes só existem fora.
#
# Subcomandos:
#   gerar         --raiz DIR --meta meta.json [--sobrescrever]
#   verificar     --raiz DIR [--sem-conferir-extras]
#   fechar-zip    --raiz DIR --zip SAIDA.zip [--anuncio ARQ]
#                 [--sobrescrever] [--sem-conferir-ordem-temporal]
#   verificar-zip --zip ARQ.zip
#
# Só biblioteca padrão. Saída de verificação sempre fecha com
# "TOTAL: n OK: x FAILED: y"; seção mecânica vazia é inválida.
import argparse
import hashlib
import json
import os
import re
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

MANIFESTO = "MANIFESTO.txt"
CLASSIFICACOES = ("PROVADO", "SIMULADO", "NÃO TESTADO")
ORDEM = ("relatorio final -> MANIFESTO.txt -> ZIP -> anuncio externo "
         "(SHA-256 do ZIP e do MANIFESTO.txt)")
NOTA = ("este manifesto nao contem o hash dele proprio nem o do ZIP; "
        "os dois sao anunciados fora do ZIP")
HEX64 = re.compile(r"^[0-9a-f]{64}$")
LINHA_SHA = re.compile(r"^([0-9a-f]{64})  (.+)$")
LINHA_EXTERNO = re.compile(
    r"^- (.+) \| sha256=([0-9a-f]{64}) \| origem=(.+)$")
AUTO_HASH = re.compile(
    r"(?i)(sha-?256|hash)\b[^:\n=]{0,40}(manifesto|zip)\s*[:=]\s*[0-9a-f]{64}")


class Erro(Exception):
    """Erro de entrada/estrutura (exit 2)."""


def sha256_bytes(dados):
    return hashlib.sha256(dados).hexdigest()


def sha256_arquivo(caminho):
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1024 * 1024), b""):
            h.update(bloco)
    return h.hexdigest()


def validar_caminho_relativo(rel):
    """Regras do caminho na seção mecânica (sha256sum -c)."""
    if not rel or rel != rel.strip():
        raise Erro(f"caminho vazio ou com espaço nas pontas: {rel!r}")
    if any(c in rel for c in "\n\r\\"):
        raise Erro(f"caminho com quebra de linha ou barra invertida: {rel!r}")
    if rel.startswith("/") or rel.startswith("./"):
        raise Erro(f"caminho não é relativo limpo: {rel!r}")
    partes = rel.split("/")
    if any(p in ("", ".", "..") or p != p.strip() for p in partes):
        raise Erro(f"caminho com componente inválido: {rel!r}")
    if partes[-1] == MANIFESTO:
        raise Erro(f"{MANIFESTO} só existe na raiz e nunca entra na "
                   f"seção mecânica: {rel!r}")


def listar_arquivos(raiz):
    """Todos os arquivos regulares sob raiz, exceto o MANIFESTO.txt
    da raiz. Symlink, arquivo especial e .git são recusados: o ZIP
    de evidências sai de uma pasta de staging limpa e explícita."""
    raiz = Path(raiz)
    if not raiz.is_dir():
        raise Erro(f"raiz não é diretório: {raiz}")
    achados = []
    for dirpath, dirnames, filenames in os.walk(raiz):
        dirnames.sort()
        for d in list(dirnames):
            p = Path(dirpath) / d
            if d == ".git":
                raise Erro(f"{p}: monte uma pasta de staging sem .git; "
                           "o ZIP leva só o que foi listado de propósito")
            if p.is_symlink():
                raise Erro(f"symlink de diretório recusado: {p}")
        for nome in sorted(filenames):
            p = Path(dirpath) / nome
            rel = p.relative_to(raiz).as_posix()
            if rel == MANIFESTO:
                continue
            if p.is_symlink() or not p.is_file():
                raise Erro(f"não é arquivo regular (symlink/especial): {rel}")
            validar_caminho_relativo(rel)
            achados.append(rel)
    achados.sort(key=lambda s: s.encode("utf-8"))
    if len(set(achados)) != len(achados):
        raise Erro("caminhos duplicados na árvore")
    return achados


def texto_limpo(valor, campo):
    if not isinstance(valor, str) or not valor.strip():
        raise Erro(f"campo obrigatório vazio: {campo}")
    if any(c in valor for c in "\n\r"):
        raise Erro(f"campo {campo} deve ser uma linha só")
    return valor.strip()


def validar_meta(meta):
    if not isinstance(meta, dict):
        raise Erro("meta deve ser um objeto JSON")
    topo = {"titulo", "artefato", "fontes", "relatorio_final",
            "substituido", "evidencias", "hashes_externos"}
    desconhecidos = set(meta) - topo
    if desconhecidos:
        raise Erro(f"campos desconhecidos na meta: {sorted(desconhecidos)}")
    saida = {}
    for campo in ("titulo", "artefato", "fontes", "substituido"):
        saida[campo] = texto_limpo(meta.get(campo), campo)
    rel = texto_limpo(meta.get("relatorio_final"), "relatorio_final")
    validar_caminho_relativo(rel)
    saida["relatorio_final"] = rel

    evidencias = meta.get("evidencias")
    if not isinstance(evidencias, list) or not evidencias:
        raise Erro("meta.evidencias: lista com pelo menos uma evidência")
    campos_ev = {"nome", "artefato", "fontes", "ambiente", "comando",
                 "pre_condicoes", "esperado", "classificacao",
                 "nao_provado"}
    saida["evidencias"] = []
    nomes = set()
    for i, ev in enumerate(evidencias):
        if not isinstance(ev, dict):
            raise Erro(f"evidencias[{i}] deve ser objeto")
        desc = set(ev) - campos_ev
        if desc:
            raise Erro(f"evidencias[{i}]: campos desconhecidos {sorted(desc)}")
        item = {}
        for campo in ("nome", "artefato", "fontes", "ambiente",
                      "comando", "esperado", "nao_provado"):
            item[campo] = texto_limpo(ev.get(campo),
                                      f"evidencias[{i}].{campo}")
        if item["nome"] in nomes:
            raise Erro(f"evidência duplicada: {item['nome']!r}")
        nomes.add(item["nome"])
        pre = ev.get("pre_condicoes")
        if isinstance(pre, list):
            if not pre:
                raise Erro(f"evidencias[{i}].pre_condicoes vazia")
            item["pre_condicoes"] = "; ".join(
                texto_limpo(p, f"evidencias[{i}].pre_condicoes[]")
                for p in pre)
        else:
            item["pre_condicoes"] = texto_limpo(
                pre, f"evidencias[{i}].pre_condicoes")
        classe = ev.get("classificacao")
        if classe not in CLASSIFICACOES:
            raise Erro(f"evidencias[{i}].classificacao deve ser uma de "
                       f"{CLASSIFICACOES}, veio {classe!r}")
        item["classificacao"] = classe
        saida["evidencias"].append(item)

    externos = meta.get("hashes_externos", [])
    if not isinstance(externos, list):
        raise Erro("meta.hashes_externos deve ser lista")
    saida["hashes_externos"] = []
    for i, ext in enumerate(externos):
        if not isinstance(ext, dict) or set(ext) - {"nome", "sha256",
                                                    "origem"}:
            raise Erro(f"hashes_externos[{i}]: use nome/sha256/origem")
        nome = texto_limpo(ext.get("nome"), f"hashes_externos[{i}].nome")
        origem = texto_limpo(ext.get("origem"),
                             f"hashes_externos[{i}].origem")
        if "|" in nome or "|" in origem:
            raise Erro(f"hashes_externos[{i}]: '|' não pode no nome/origem")
        sha = ext.get("sha256")
        if not isinstance(sha, str) or not HEX64.match(sha):
            raise Erro(f"hashes_externos[{i}].sha256: 64 hex minúsculos")
        saida["hashes_externos"].append(
            {"nome": nome, "sha256": sha, "origem": origem})
    return saida


def gerar(args):
    raiz = Path(args.raiz)
    arquivos = listar_arquivos(raiz)
    if not arquivos:
        raise Erro("árvore vazia: seção mecânica vazia é inválida; "
                   "o ZIP precisa de conteúdo além do manifesto")
    try:
        meta = validar_meta(json.loads(
            Path(args.meta).read_text(encoding="utf-8")))
    except json.JSONDecodeError as e:
        raise Erro(f"meta não é JSON válido: {e}")
    if meta["relatorio_final"] not in arquivos:
        raise Erro(f"relatório final {meta['relatorio_final']!r} não está "
                   "na árvore: a ordem é relatório final ANTES do manifesto")
    if (raiz / meta["relatorio_final"]).stat().st_size == 0:
        raise Erro("relatório final vazio")
    for ext in meta["hashes_externos"]:
        if ext["nome"] in arquivos:
            raise Erro(f"hash externo {ext['nome']!r} também está no ZIP: "
                       "arquivo dentro do ZIP vai na seção mecânica, "
                       "não nos hashes externos")
    destino = raiz / MANIFESTO
    if destino.exists() and not args.sobrescrever:
        raise Erro(f"{destino} já existe; use --sobrescrever para regerar "
                   "(e feche um ZIP novo: o anúncio antigo não vale mais)")
    gerado_em = args.gerado_em or datetime.now(timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%SZ")
    if not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", gerado_em):
        raise Erro("--gerado-em deve ser AAAA-MM-DDTHH:MM:SSZ")

    linhas = [
        "IBEX-MANIFESTO-EVIDENCIAS v1",
        f"Titulo: {meta['titulo']}",
        f"Artefato: {meta['artefato']}",
        f"Fontes: {meta['fontes']}",
        f"Relatorio-final: {meta['relatorio_final']}",
        f"Substituido: {meta['substituido']}",
        f"Gerado-em: {gerado_em}",
        f"Ordem-de-fechamento: {ORDEM}",
        f"Nota-auto-referencia: {NOTA}",
        "",
        "[EVIDENCIAS]",
    ]
    for ev in meta["evidencias"]:
        linhas += [
            f"Evidencia: {ev['nome']}",
            f"  Artefato: {ev['artefato']}",
            f"  Fontes: {ev['fontes']}",
            f"  Ambiente: {ev['ambiente']}",
            f"  Comando: {ev['comando']}",
            f"  Pre-condicoes: {ev['pre_condicoes']}",
            f"  Esperado: {ev['esperado']}",
            f"  Classificacao: {ev['classificacao']}",
            f"  Nao-provado: {ev['nao_provado']}",
            "",
        ]
    linhas.append("[HASHES-EXTERNOS]")
    linhas.append("# Arquivos FORA do ZIP. Não entram na seção mecânica "
                  "nem no sha256sum -c.")
    if meta["hashes_externos"]:
        for ext in meta["hashes_externos"]:
            linhas.append(f"- {ext['nome']} | sha256={ext['sha256']} "
                          f"| origem={ext['origem']}")
    else:
        linhas.append("nenhum")
    linhas += ["", "[SHA256SUM-C]",
               "# Da raiz extraída: extrair esta seção e rodar "
               "sha256sum -c nela."]
    for rel in arquivos:
        linhas.append(f"{sha256_arquivo(raiz / rel)}  {rel}")
    linhas += ["[FIM]", ""]
    texto = "\n".join(linhas)
    # Escrita atômica: manifesto pela metade nunca parece pronto.
    tmp = raiz / (MANIFESTO + ".tmp")
    tmp.write_text(texto, encoding="utf-8", newline="\n")
    os.replace(tmp, destino)
    print(f"MANIFESTO gerado: {destino}")
    print(f"Arquivos na seção mecânica: {len(arquivos)} "
          f"(relatório final: {meta['relatorio_final']})")
    print("Próximo passo: fechar-zip; depois anunciar fora do ZIP o "
          "SHA-256 do ZIP e deste manifesto.")
    return 0


def parse_manifesto(texto):
    """Valida a estrutura; devolve dict. Erro estrutural = Erro."""
    if "\r" in texto:
        raise Erro("manifesto com CR: esperado LF")
    if AUTO_HASH.search(texto):
        raise Erro("manifesto contém hash dele próprio ou do ZIP: "
                   "isso só pode existir no anúncio externo")
    linhas = texto.split("\n")
    if not linhas or linhas[0] != "IBEX-MANIFESTO-EVIDENCIAS v1":
        raise Erro("primeira linha deve ser 'IBEX-MANIFESTO-EVIDENCIAS v1'")
    for marcador in ("[EVIDENCIAS]", "[HASHES-EXTERNOS]",
                     "[SHA256SUM-C]", "[FIM]"):
        if linhas.count(marcador) != 1:
            raise Erro(f"marcador {marcador} deve aparecer exatamente 1 vez")
    i_ev = linhas.index("[EVIDENCIAS]")
    i_ext = linhas.index("[HASHES-EXTERNOS]")
    i_sha = linhas.index("[SHA256SUM-C]")
    i_fim = linhas.index("[FIM]")
    if not (0 < i_ev < i_ext < i_sha < i_fim):
        raise Erro("seções fora de ordem: EVIDENCIAS, HASHES-EXTERNOS, "
                   "SHA256SUM-C, FIM")
    if any(l.strip() for l in linhas[i_fim + 1:]):
        raise Erro("conteúdo depois de [FIM]")

    topo = {}
    for linha in linhas[1:i_ev]:
        if not linha.strip():
            continue
        m = re.match(r"^([A-Za-z-]+): (.+)$", linha)
        if not m:
            raise Erro(f"linha de topo inválida: {linha!r}")
        if m.group(1) in topo:
            raise Erro(f"campo de topo duplicado: {m.group(1)}")
        topo[m.group(1)] = m.group(2).strip()
    for campo in ("Titulo", "Artefato", "Fontes", "Relatorio-final",
                  "Substituido", "Gerado-em", "Ordem-de-fechamento",
                  "Nota-auto-referencia"):
        if not topo.get(campo):
            raise Erro(f"campo de topo ausente/vazio: {campo}")
    if topo["Ordem-de-fechamento"] != ORDEM:
        raise Erro("Ordem-de-fechamento divergente do protocolo")
    if topo["Nota-auto-referencia"] != NOTA:
        raise Erro("Nota-auto-referencia divergente do protocolo")
    validar_caminho_relativo(topo["Relatorio-final"])

    evidencias, atual = [], None
    for linha in linhas[i_ev + 1:i_ext]:
        if not linha.strip():
            continue
        m = re.match(r"^Evidencia: (.+)$", linha)
        if m:
            atual = {"nome": m.group(1).strip()}
            evidencias.append(atual)
            continue
        m = re.match(r"^  ([A-Za-z-]+): (.+)$", linha)
        if not m or atual is None:
            raise Erro(f"linha de evidência inválida: {linha!r}")
        if m.group(1) in atual:
            raise Erro(f"campo duplicado na evidência: {m.group(1)}")
        atual[m.group(1)] = m.group(2).strip()
    if not evidencias:
        raise Erro("seção [EVIDENCIAS] vazia é inválida")
    for ev in evidencias:
        for campo in ("Artefato", "Fontes", "Ambiente", "Comando",
                      "Pre-condicoes", "Esperado", "Classificacao",
                      "Nao-provado"):
            if not ev.get(campo):
                raise Erro(f"evidência {ev.get('nome')!r} sem {campo}")
        if ev["Classificacao"] not in CLASSIFICACOES:
            raise Erro(f"classificação inválida em {ev['nome']!r}: "
                       f"{ev['Classificacao']!r} (use {CLASSIFICACOES})")
    if len({ev["nome"] for ev in evidencias}) != len(evidencias):
        raise Erro("nomes de evidência duplicados")

    externos = []
    for linha in linhas[i_ext + 1:i_sha]:
        if not linha.strip() or linha.startswith("#"):
            continue
        if linha == "nenhum":
            externos.append(None)
            continue
        m = LINHA_EXTERNO.match(linha)
        if not m:
            raise Erro(f"linha de hash externo inválida: {linha!r}")
        externos.append({"nome": m.group(1), "sha256": m.group(2),
                         "origem": m.group(3)})
    if not externos:
        raise Erro("seção [HASHES-EXTERNOS] vazia é inválida: "
                   "escreva 'nenhum' se não há arquivo externo")
    if None in externos and len(externos) > 1:
        raise Erro("'nenhum' misturado com hashes externos")
    externos = [e for e in externos if e]

    mecanica = []
    for linha in linhas[i_sha + 1:i_fim]:
        if not linha.strip() or linha.startswith("#"):
            continue
        m = LINHA_SHA.match(linha)
        if not m:
            raise Erro(f"linha mecânica fora do formato sha256sum: "
                       f"{linha!r}")
        validar_caminho_relativo(m.group(2))
        mecanica.append((m.group(2), m.group(1)))
    if not mecanica:
        raise Erro("seção [SHA256SUM-C] vazia é inválida")
    caminhos = [c for c, _ in mecanica]
    if len(set(caminhos)) != len(caminhos):
        raise Erro("caminhos duplicados na seção mecânica")
    if caminhos != sorted(caminhos, key=lambda s: s.encode("utf-8")):
        raise Erro("seção mecânica fora de ordem (ordenar por caminho)")
    if topo["Relatorio-final"] not in caminhos:
        raise Erro("relatório final fora da seção mecânica")
    for ext in externos:
        if ext["nome"] in caminhos:
            raise Erro(f"hash externo {ext['nome']!r} também está na "
                       "seção mecânica")
    return {"topo": topo, "evidencias": evidencias,
            "externos": externos, "mecanica": mecanica}


def relatorio_verificacao(resultados):
    """resultados: lista de (ok, rotulo). Imprime e devolve exit."""
    ok = sum(1 for bom, _ in resultados if bom)
    for bom, rotulo in resultados:
        print(f"{'OK' if bom else 'FAILED'}  {rotulo}")
    print(f"TOTAL: {len(resultados)} OK: {ok} "
          f"FAILED: {len(resultados) - ok}")
    return 0 if ok == len(resultados) and resultados else 1


def verificar_arvore(raiz, conferir_extras=True):
    raiz = Path(raiz)
    manifesto_path = raiz / MANIFESTO
    if not manifesto_path.is_file() or manifesto_path.is_symlink():
        raise Erro(f"{manifesto_path} ausente: todo ZIP leva "
                   f"{MANIFESTO} na raiz")
    manifesto = parse_manifesto(
        manifesto_path.read_text(encoding="utf-8"))
    resultados = []
    for rel, esperado in manifesto["mecanica"]:
        p = raiz / rel
        if p.is_symlink() or not p.is_file():
            resultados.append((False, f"{rel} (ausente ou não regular)"))
        elif sha256_arquivo(p) != esperado:
            resultados.append((False, f"{rel} (hash diverge)"))
        else:
            resultados.append((True, rel))
    if conferir_extras:
        listados = {rel for rel, _ in manifesto["mecanica"]}
        for rel in listar_arquivos(raiz):
            if rel not in listados:
                resultados.append((False, f"{rel} (extra, fora do "
                                          "manifesto)"))
    return manifesto, resultados


def verificar(args):
    _, resultados = verificar_arvore(
        args.raiz, conferir_extras=not args.sem_conferir_extras)
    return relatorio_verificacao(resultados)


def dentro_de(caminho, raiz):
    try:
        Path(caminho).resolve().relative_to(Path(raiz).resolve())
        return True
    except ValueError:
        return False


def anuncio(zip_path, manifesto_bytes, total_arquivos, resultados):
    ok = sum(1 for bom, _ in resultados if bom)
    return "\n".join([
        "ANUNCIO EXTERNO (fora do ZIP)",
        f"ZIP: {Path(zip_path).name}",
        f"SHA256-ZIP: {sha256_arquivo(zip_path)}",
        f"MANIFESTO: {MANIFESTO} (na raiz do ZIP)",
        f"SHA256-MANIFESTO: {sha256_bytes(manifesto_bytes)}",
        f"Arquivos-no-ZIP: {total_arquivos} "
        f"(incluindo {MANIFESTO})",
        f"Verificacao-interna: TOTAL: {len(resultados)} OK: {ok} "
        f"FAILED: {len(resultados) - ok}",
    ]) + "\n"


def verificar_zip_conteudo(zip_path):
    """Devolve (manifesto, resultados, manifesto_bytes, n_arquivos)."""
    try:
        zf = zipfile.ZipFile(zip_path)
    except (zipfile.BadZipFile, OSError) as e:
        raise Erro(f"ZIP ilegível: {zip_path}: {e}")
    with zf:
        nomes = [i.filename for i in zf.infolist()
                 if not i.filename.endswith("/")]
        if len(set(nomes)) != len(nomes):
            raise Erro("ZIP com entradas duplicadas")
        for nome in nomes:
            if nome != MANIFESTO:
                validar_caminho_relativo(nome)
        if nomes.count(MANIFESTO) != 1:
            raise Erro(f"ZIP sem {MANIFESTO} único na raiz")
        manifesto_bytes = zf.read(MANIFESTO)
        manifesto = parse_manifesto(manifesto_bytes.decode("utf-8"))
        resultados = []
        for rel, esperado in manifesto["mecanica"]:
            if rel not in nomes:
                resultados.append((False, f"{rel} (ausente no ZIP)"))
                continue
            h = hashlib.sha256()
            with zf.open(rel) as f:
                for bloco in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(bloco)
            resultados.append((h.hexdigest() == esperado,
                               rel if h.hexdigest() == esperado
                               else f"{rel} (hash diverge)"))
        listados = {rel for rel, _ in manifesto["mecanica"]}
        for nome in nomes:
            if nome != MANIFESTO and nome not in listados:
                resultados.append((False, f"{nome} (extra, fora do "
                                          "manifesto)"))
        return manifesto, resultados, manifesto_bytes, len(nomes)


def verificar_zip(args):
    _, resultados, manifesto_bytes, n = verificar_zip_conteudo(args.zip)
    codigo = relatorio_verificacao(resultados)
    if codigo == 0:
        print(anuncio(args.zip, manifesto_bytes, n, resultados),
              end="")
    return codigo


def fechar_zip(args):
    raiz = Path(args.raiz)
    zip_path = Path(args.zip)
    if dentro_de(zip_path, raiz):
        raise Erro("o ZIP não pode ficar dentro da raiz que ele "
                   "empacota (auto-inclusão)")
    if args.anuncio and dentro_de(args.anuncio, raiz):
        raise Erro("o anúncio é externo: não pode ficar dentro da raiz/ZIP")
    for destino in (zip_path, Path(args.anuncio) if args.anuncio else None):
        if destino is not None and destino.exists() \
                and not args.sobrescrever:
            raise Erro(f"{destino} já existe; use --sobrescrever "
                       "(anúncio anterior deixa de valer)")
    # Ordem do protocolo: relatório final -> manifesto -> ZIP.
    # Se o relatório mudou depois do manifesto, o hash não fecha e
    # a verificação abaixo barra o ZIP antes de ele existir.
    manifesto, resultados = verificar_arvore(raiz, conferir_extras=True)
    if any(not bom for bom, _ in resultados):
        relatorio_verificacao(resultados)
        raise Erro("verificação falhou: ZIP NÃO fechado. Corrija a "
                   "árvore ou regere o manifesto (relatório final "
                   "primeiro) e tente de novo")
    relatorio = raiz / manifesto["topo"]["Relatorio-final"]
    if not args.sem_conferir_ordem_temporal and \
            (raiz / MANIFESTO).stat().st_mtime_ns < \
            relatorio.stat().st_mtime_ns:
        raise Erro("MANIFESTO.txt mais velho que o relatório final: "
                   "ordem violada (relatório final -> manifesto). "
                   "Regere o manifesto; --sem-conferir-ordem-temporal "
                   "só para reempacotar extração com timestamps "
                   "preservados")

    arquivos = [rel for rel, _ in manifesto["mecanica"]]
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    tmp = zip_path.with_name(zip_path.name + ".tmp")
    try:
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED,
                             compresslevel=9) as zf:
            for rel in sorted(arquivos + [MANIFESTO],
                              key=lambda s: s.encode("utf-8")):
                p = raiz / rel
                info = zipfile.ZipInfo(rel)
                info.date_time = datetime.fromtimestamp(
                    p.stat().st_mtime).timetuple()[:6]
                if info.date_time[0] < 1980:
                    info.date_time = (1980, 1, 1, 0, 0, 0)
                info.external_attr = (p.stat().st_mode & 0xFFFF) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                with open(p, "rb") as f, zf.open(info, "w") as destino_f:
                    for bloco in iter(lambda: f.read(1024 * 1024), b""):
                        destino_f.write(bloco)
        # Confere o ZIP fechado por dentro antes de anunciar.
        _, resultados_zip, manifesto_bytes, n = \
            verificar_zip_conteudo(tmp)
        if any(not bom for bom, _ in resultados_zip):
            relatorio_verificacao(resultados_zip)
            raise Erro("ZIP recém-fechado não verificou por dentro; "
                       "descartado, nada anunciado")
        os.replace(tmp, zip_path)
    finally:
        if tmp.exists():
            tmp.unlink()
    texto_anuncio = anuncio(zip_path, manifesto_bytes, n,
                            resultados_zip)
    print(f"ZIP fechado: {zip_path}")
    print(texto_anuncio, end="")
    if args.anuncio:
        Path(args.anuncio).parent.mkdir(parents=True, exist_ok=True)
        Path(args.anuncio).write_text(texto_anuncio, encoding="utf-8")
        print(f"Anúncio externo gravado em: {args.anuncio} "
              "(fora do ZIP, como manda o protocolo)")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Manifesto de evidências e fechamento de ZIP "
                    "(docs/manifesto-evidencias.md)")
    sub = parser.add_subparsers(dest="comando", required=True)

    p = sub.add_parser("gerar", help="gera MANIFESTO.txt na raiz")
    p.add_argument("--raiz", required=True)
    p.add_argument("--meta", required=True, help="JSON da entrega")
    p.add_argument("--sobrescrever", action="store_true")
    p.add_argument("--gerado-em", help="AAAA-MM-DDTHH:MM:SSZ "
                                       "(padrão: agora, UTC)")
    p.set_defaults(func=gerar)

    p = sub.add_parser("verificar", help="verifica árvore extraída")
    p.add_argument("--raiz", required=True)
    p.add_argument("--sem-conferir-extras", action="store_true",
                   help="não falha por arquivo fora do manifesto "
                        "(padrão: falha; ZIP de evidência é fechado)")
    p.set_defaults(func=verificar)

    p = sub.add_parser("fechar-zip", help="verifica e fecha o ZIP")
    p.add_argument("--raiz", required=True)
    p.add_argument("--zip", required=True)
    p.add_argument("--anuncio", help="grava o anúncio externo aqui "
                                     "(fora da raiz)")
    p.add_argument("--sobrescrever", action="store_true")
    p.add_argument("--sem-conferir-ordem-temporal",
                   action="store_true")
    p.set_defaults(func=fechar_zip)

    p = sub.add_parser("verificar-zip",
                       help="verifica o ZIP por dentro e reanuncia")
    p.add_argument("--zip", required=True)
    p.set_defaults(func=verificar_zip)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except Erro as e:
        print(f"ERRO: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
