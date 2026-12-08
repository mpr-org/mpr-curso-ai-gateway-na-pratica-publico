"""Testa o ajudante montar_corpo.py, que o testar-guardrail.sh usa no host.

Só biblioteca padrão; roda em qualquer SO da matriz (python3 -I testar_corpo.py).
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
AJUDANTE = os.path.join(AQUI, "montar_corpo.py")


def rodar(*args):
    return subprocess.run(
        [sys.executable, "-I", AJUDANTE, *args], capture_output=True, text=True, check=True
    ).stdout.strip()


class MontarCorpo(unittest.TestCase):
    def test_chat_com_escapes(self):
        corpo = json.loads(rodar("chat", "m", "Au\\u200brora \\u0410"))
        self.assertEqual(corpo["messages"][0]["content"], "Au​rora А")
        self.assertNotIn("stream", corpo)

    def test_chat_stream(self):
        self.assertTrue(json.loads(rodar("chat", "m", "oi", "stream"))["stream"])

    def test_texto_com_acento_direto(self):
        self.assertEqual(json.loads(rodar("chat", "m", "AURÓRA"))["messages"][0]["content"], "AURÓRA")

    def test_ferramenta(self):
        corpo = json.loads(rodar("ferramenta", "m", "projeto Aurora"))
        argumentos = corpo["messages"][1]["tool_calls"][0]["function"]["arguments"]
        self.assertIn("Aurora", json.loads(argumentos)["termo"])

    def test_resultado_de_ferramenta(self):
        corpo = json.loads(rodar("resultado", "m", "projeto Aurora"))
        self.assertEqual(corpo["messages"][2]["role"], "tool")
        self.assertIn("Aurora", corpo["messages"][2]["content"])
        self.assertNotIn("Aurora", corpo["messages"][1]["tool_calls"][0]["function"]["arguments"])

    def test_imagem(self):
        partes = json.loads(rodar("imagem", "m", "olá"))["messages"][0]["content"]
        self.assertEqual([p["type"] for p in partes], ["text", "image_url"])
        self.assertTrue(partes[1]["image_url"]["url"].startswith("data:image/png;base64,"))

    def test_ttft_mede_o_primeiro_pedaco(self):
        import http.server
        import threading

        class Servidor(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                self.rfile.read(int(self.headers["Content-Length"]))
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(b'data: {"choices":[{"delta":{"role":"assistant","content":""}}]}\n\n')
                self.wfile.flush()
                time.sleep(0.2)
                self.wfile.write(b'data: {"choices":[{"delta":{"content":"oi"}}]}\n\n')
                self.wfile.flush()
                time.sleep(0.2)
                self.wfile.write(b"data: [DONE]\n\n")

            def log_message(self, *args):
                pass

        servidor = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Servidor)
        threading.Thread(target=servidor.serve_forever, daemon=True).start()
        try:
            url = f"http://127.0.0.1:{servidor.server_address[1]}/v1/chat/completions"
            status, primeiro, total = rodar("ttft", url, "k", "{}").split()
        finally:
            servidor.shutdown()
        self.assertEqual(status, "200")
        self.assertTrue(0.15 < float(primeiro) < 0.35, primeiro)
        self.assertTrue(float(total) > float(primeiro) + 0.15, total)

    def test_mesclar(self):
        corpo = json.loads(rodar("mesclar", '{"a": 1}', '{"guardrails": []}'))
        self.assertEqual(corpo, {"a": 1, "guardrails": []})

    def test_campo(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"key": "sk-x"}, f)
        try:
            self.assertEqual(rodar("campo", f.name, "key"), "sk-x")
            self.assertEqual(rodar("campo", f.name, "ausente"), "")
        finally:
            os.unlink(f.name)

    def test_campo_arquivo_invalido(self):
        self.assertEqual(rodar("campo", "/nao/existe.json", "key"), "")

    def test_estatistica(self):
        saida = rodar("estatistica", "0.010", "0.020", "0.030")
        self.assertIn("n=3", saida)
        self.assertIn("mediana=20.0ms", saida)


if __name__ == "__main__":
    unittest.main(verbosity=1)
