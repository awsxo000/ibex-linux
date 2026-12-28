#!/usr/bin/env python3
# Testes locais (só diretório temporário) de manifesto-evidencias.py.
# Uso: python3 scripts/test-manifesto-evidencias.py
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

SCRIPT = Path(__file__).with_name("manifesto-evidencias.py")


def sha(dados):
    return hashlib.sha256(dados).hexdigest()


class ManifestoTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="manifesto-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.raiz = self.tmp / "staging"
        (self.raiz / "capturas").mkdir(parents=True)
        (self.raiz / "relatorio.md").write_text(
            "# Relatório final\nfeito.\n", encoding="utf-8")
        (self.raiz / "fontes.txt").write_text("fontes v1\n",
                                              encoding="utf-8")
        (self.raiz / "capturas" / "tela 1.txt").write_text(
            "captura\n", encoding="utf-8")
        self.meta = {
            "titulo": "Entrega de teste",
            "artefato": "fontes.txt + capturas",
            "fontes": "distro scripts/ (teste)",
            "relatorio_final": "relatorio.md",
            "substituido": "nenhum (primeira entrega de teste)",
            "evidencias": [{
                "nome": "teste local do manifesto",
                "artefato": "scripts/manifesto-evidencias.py",
                "fontes": "árvore de teste",
                "ambiente": "diretório temporário local",
                "comando": "python3 scripts/test-manifesto-evidencias.py",
                "pre_condicoes": ["relatório final pronto"],
                "esperado": "TOTAL fecha com FAILED: 0",
                "classificacao": "PROVADO",
                "nao_provado": "nada fora do diretório temporário",
            }],
            "hashes_externos": [{
                "nome": "ibex-teste.iso",
                "sha256": "a" * 64,
                "origem": "máquina de build (fora do ZIP)",
            }],
        }
        self.meta_path = self.tmp / "meta.json"
        self.gravar_meta()

    def gravar_meta(self):
        self.meta_path.write_text(json.dumps(self.meta,
                                             ensure_ascii=False),
                                  encoding="utf-8")

    def rodar(self, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args],
            capture_output=True, text=True)

    def gerar(self, *extra):
        return self.rodar("gerar", "--raiz", str(self.raiz),
                          "--meta", str(self.meta_path),
                          "--gerado-em", "2026-12-26T15:00:00Z", *extra)

    def gerar_ok(self):
        r = self.gerar()
        self.assertEqual(r.returncode, 0, r.stderr)
        return (self.raiz / "MANIFESTO.txt").read_text(encoding="utf-8")

    def fechar(self, *extra):
        return self.rodar("fechar-zip", "--raiz", str(self.raiz),
                          "--zip", str(self.tmp / "entrega.zip"), *extra)

    # --- caminho feliz -------------------------------------------------
    def test_gerar_e_verificar(self):
        texto = self.gerar_ok()
        self.assertIn("[SHA256SUM-C]", texto)
        self.assertNotIn("  MANIFESTO.txt", texto)
        # hash externo fica fora da seção mecânica
        mecanica = texto.split("[SHA256SUM-C]")[1]
        self.assertNotIn("ibex-teste.iso", mecanica)
        self.assertIn("ibex-teste.iso", texto.split("[HASHES-EXTERNOS]")[1])
        r = self.rodar("verificar", "--raiz", str(self.raiz))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("TOTAL: 3 OK: 3 FAILED: 0", r.stdout)

    @unittest.skipUnless(shutil.which("sha256sum"), "sem sha256sum")
    def test_secao_mecanica_passa_no_sha256sum_c(self):
        texto = self.gerar_ok()
        secao = texto.split("[SHA256SUM-C]\n")[1].split("[FIM]")[0]
        linhas = [l for l in secao.splitlines()
                  if l and not l.startswith("#")]
        r = subprocess.run(["sha256sum", "-c", "-"],
                           input="\n".join(linhas) + "\n",
                           capture_output=True, text=True,
                           cwd=self.raiz)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(r.stdout.count(": OK"), 3)

    def test_fechar_zip_e_anuncio_externo(self):
        self.gerar_ok()
        anuncio = self.tmp / "anuncio.txt"
        r = self.fechar("--anuncio", str(anuncio))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        zip_path = self.tmp / "entrega.zip"
        with zipfile.ZipFile(zip_path) as zf:
            self.assertEqual(sorted(zf.namelist()),
                             ["MANIFESTO.txt", "capturas/tela 1.txt",
                              "fontes.txt", "relatorio.md"])
            manifesto_bytes = zf.read("MANIFESTO.txt")
        texto_anuncio = anuncio.read_text(encoding="utf-8")
        self.assertIn(f"SHA256-ZIP: {sha(zip_path.read_bytes())}",
                      texto_anuncio)
        self.assertIn(f"SHA256-MANIFESTO: {sha(manifesto_bytes)}",
                      texto_anuncio)
        # o anúncio não está dentro do ZIP nem dentro do manifesto
        self.assertNotIn(sha(zip_path.read_bytes()),
                         manifesto_bytes.decode("utf-8"))
        r = self.rodar("verificar-zip", "--zip", str(zip_path))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("TOTAL: 3 OK: 3 FAILED: 0", r.stdout)

    # --- ordem do protocolo -------------------------------------------
    def test_relatorio_editado_depois_do_manifesto_barra_zip(self):
        self.gerar_ok()
        (self.raiz / "relatorio.md").write_text("# mudou\n",
                                                encoding="utf-8")
        r = self.fechar()
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse((self.tmp / "entrega.zip").exists())
        self.assertIn("FAILED", r.stdout)

    def test_manifesto_mais_velho_que_relatorio_barra_zip(self):
        self.gerar_ok()
        velho = (self.raiz / "relatorio.md").stat().st_mtime - 100
        os.utime(self.raiz / "MANIFESTO.txt", (velho, velho))
        r = self.fechar()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("ordem violada", r.stderr)

    def test_gerar_sem_relatorio_final_recusa(self):
        (self.raiz / "relatorio.md").unlink()
        r = self.gerar()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("relatório final", r.stderr)

    def test_zip_dentro_da_raiz_recusa(self):
        self.gerar_ok()
        r = self.rodar("fechar-zip", "--raiz", str(self.raiz),
                       "--zip", str(self.raiz / "entrega.zip"))
        self.assertNotEqual(r.returncode, 0)

    def test_nao_sobrescreve_sem_flag(self):
        self.gerar_ok()
        self.assertNotEqual(self.gerar().returncode, 0)
        self.assertEqual(self.gerar("--sobrescrever").returncode, 0)
        self.assertEqual(self.fechar().returncode, 0)
        self.assertNotEqual(self.fechar().returncode, 0)

    # --- verificação pega adulteração ----------------------------------
    def test_arquivo_adulterado_e_extra_e_ausente(self):
        self.gerar_ok()
        (self.raiz / "fontes.txt").write_text("adulterado\n",
                                              encoding="utf-8")
        (self.raiz / "extra.txt").write_text("extra\n", encoding="utf-8")
        (self.raiz / "capturas" / "tela 1.txt").unlink()
        r = self.rodar("verificar", "--raiz", str(self.raiz))
        self.assertEqual(r.returncode, 1)
        self.assertIn("TOTAL: 4 OK: 1 FAILED: 3", r.stdout)

    def test_zip_adulterado_falha(self):
        self.gerar_ok()
        self.assertEqual(self.fechar().returncode, 0)
        adulterado = self.tmp / "adulterado.zip"
        with zipfile.ZipFile(self.tmp / "entrega.zip") as zin, \
                zipfile.ZipFile(adulterado, "w") as zout:
            for nome in zin.namelist():
                dados = zin.read(nome)
                if nome == "fontes.txt":
                    dados = b"adulterado\n"
                zout.writestr(nome, dados)
        r = self.rodar("verificar-zip", "--zip", str(adulterado))
        self.assertEqual(r.returncode, 1)
        self.assertIn("FAILED: 1", r.stdout)

    def test_zip_sem_manifesto_recusa(self):
        sem = self.tmp / "sem.zip"
        with zipfile.ZipFile(sem, "w") as zf:
            zf.writestr("fontes.txt", "x")
        r = self.rodar("verificar-zip", "--zip", str(sem))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("MANIFESTO.txt", r.stderr)

    # --- estrutura inválida --------------------------------------------
    def adulterar_manifesto(self, funcao):
        r = self.gerar("--sobrescrever")
        self.assertEqual(r.returncode, 0, r.stderr)
        texto = (self.raiz / "MANIFESTO.txt").read_text(encoding="utf-8")
        (self.raiz / "MANIFESTO.txt").write_text(funcao(texto),
                                                 encoding="utf-8")
        return self.rodar("verificar", "--raiz", str(self.raiz))

    def test_secao_mecanica_vazia_invalida(self):
        def esvaziar(texto):
            cabeca, resto = texto.split("[SHA256SUM-C]\n")
            return cabeca + "[SHA256SUM-C]\n[FIM]\n"
        r = self.adulterar_manifesto(esvaziar)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("vazia", r.stderr)

    def test_caminho_duplicado_e_absoluto_invalidos(self):
        def duplicar(texto):
            linha = [l for l in texto.splitlines()
                     if l.endswith("  fontes.txt")][0]
            return texto.replace("[FIM]", linha + "\n[FIM]")
        self.assertNotEqual(self.adulterar_manifesto(duplicar)
                            .returncode, 0)
        def absoluto(texto):
            return texto.replace("  fontes.txt", "  /etc/fontes.txt")
        self.assertNotEqual(self.adulterar_manifesto(absoluto)
                            .returncode, 0)

    def test_manifesto_listado_na_secao_mecanica_invalido(self):
        def listar(texto):
            return texto.replace(
                "[FIM]", "0" * 64 + "  MANIFESTO.txt\n[FIM]")
        self.assertNotEqual(self.adulterar_manifesto(listar)
                            .returncode, 0)

    def test_auto_hash_no_manifesto_invalido(self):
        def injetar(texto):
            return texto.replace(
                "[EVIDENCIAS]",
                "SHA256 do ZIP: " + "b" * 64 + "\n\n[EVIDENCIAS]")
        r = self.adulterar_manifesto(injetar)
        self.assertNotEqual(r.returncode, 0)

    def test_classificacao_invalida_e_campo_faltando(self):
        self.meta["evidencias"][0]["classificacao"] = "MAIS OU MENOS"
        self.gravar_meta()
        self.assertNotEqual(self.gerar().returncode, 0)
        self.meta["evidencias"][0]["classificacao"] = "SIMULADO"
        self.meta["evidencias"][0]["nao_provado"] = "  "
        self.gravar_meta()
        self.assertNotEqual(self.gerar().returncode, 0)
        del self.meta["substituido"]
        self.meta["evidencias"][0]["nao_provado"] = "hardware real"
        self.gravar_meta()
        self.assertNotEqual(self.gerar().returncode, 0)

    def test_hash_externo_malformado_ou_duplicado(self):
        self.meta["hashes_externos"][0]["sha256"] = "xyz"
        self.gravar_meta()
        self.assertNotEqual(self.gerar().returncode, 0)
        self.meta["hashes_externos"][0]["sha256"] = "a" * 64
        self.meta["hashes_externos"][0]["nome"] = "fontes.txt"
        self.gravar_meta()
        r = self.gerar()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("seção mecânica", r.stderr)

    def test_arvore_vazia_e_symlink_recusados(self):
        vazia = self.tmp / "vazia"
        vazia.mkdir()
        r = self.rodar("gerar", "--raiz", str(vazia),
                       "--meta", str(self.meta_path))
        self.assertNotEqual(r.returncode, 0)
        os.symlink(self.raiz / "fontes.txt", self.raiz / "link.txt")
        r = self.gerar()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("symlink", r.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
