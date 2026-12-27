"""cd distribution && python -m unittest test_ia — sin Codex: se le dan los eventos que escribe `codex exec --json`."""
import contextlib
import io
import json
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest import mock

import ia

TOOL = {"type": "function", "function": {
    "name": "crear_evento", "description": "Añade un evento",
    "parameters": {"type": "object", "properties": {"titulo": {"type": "string"}}, "required": ["titulo"]},
}}
TOOLS = [TOOL["function"]]
TOKEN = "x" * 40


def events(answer, *before):
    said = {"type": "item.completed", "item": {"type": "agent_message", "text": json.dumps(answer)}}
    return [json.dumps(event) for event in [*before, said, {"type": "turn.completed"}]]


class Reading(unittest.TestCase):
    def test_a_change_becomes_a_tool_call(self):
        answer = {"texto": "", "llamadas": [
            {"nombre": "crear_evento", "argumentos": '{"titulo":"Dentista"}'},
            {"nombre": "borrar_todo", "argumentos": "{}"},
            {"nombre": "crear_evento", "argumentos": "esto no es JSON"},
        ]}
        turn = ia.message(*ia.read(events(answer), False), TOOLS)
        self.assertEqual([call["function"] for call in turn["tool_calls"]],
                         [{"name": "crear_evento", "arguments": '{"titulo":"Dentista"}'}])

    def test_nothing_more_to_say_is_not_a_failure(self):
        self.assertEqual(ia.message(*ia.read(events({"texto": "", "llamadas": []}), False), TOOLS), {"role": "assistant", "content": ""})

    def test_only_pages_it_has_seen_are_sources(self):
        search = {"type": "item.completed", "item": {"type": "web_search", "results": [{"url": "https://www.rtve.es/a"}]}}
        answer = {"texto": "Ganó.", "fuentes": [{"titulo": "RTVE", "url": "https://rtve.es/b"}, {"titulo": "X", "url": "https://x.es"}]}
        turn = ia.message(*ia.read(events(answer, search), True), [])
        self.assertEqual([one["url_citation"]["title"] for one in turn["annotations"]], ["RTVE"])
        # Sin haber buscado, ninguna vale.
        self.assertNotIn("annotations", ia.message(*ia.read(events(answer), True), []))

    def test_anything_else_is_cut(self):
        for kind in ["command_execution", "mcp_tool_call", "file_change", "algo_nuevo"]:
            with self.assertRaises(ia.Failure):
                ia.read(events({"texto": "Hola"}, {"type": "item.started", "item": {"type": kind}}), True)
        with self.assertRaises(ia.Failure):
            ia.read(events({"texto": "Hola"}, {"type": "item.started", "item": {"type": "web_search"}}), False)
        # Así llega la búsqueda; sin buscar, o con otro nombre, es otra cosa.
        wrapped = {"type": "item.started", "item": {"type": "tool_call", "tool": "exec"}}
        ia.read(events({"texto": "Hola"}, wrapped), True)
        for item, searches in [(wrapped, False), ({"type": "item.started", "item": {"type": "tool_call", "tool": "otra"}}, True)]:
            with self.assertRaises(ia.Failure):
                ia.read(events({"texto": "Hola"}, item), searches)

    def test_half_an_answer_is_not_an_answer(self):
        with self.assertRaises(ia.Failure):
            ia.read(events({"texto": "", "llamadas": []})[:-1], False)

    def test_the_log_never_says_what_was_asked(self):
        log = io.StringIO()
        with contextlib.redirect_stderr(log), self.assertRaises(ia.Failure):
            ia.read([json.dumps({"type": "error", "message": "bad request: cita con el psicólogo"})], False)
        self.assertNotIn("psicólogo", log.getvalue())

    def test_failures_are_explained(self):
        def failing(text):
            with self.assertRaises(ia.Failure) as caught:
                ia.read([json.dumps({"type": "turn.failed", "error": {"message": text}})], False)
            return caught.exception
        self.assertIn("caducado", str(failing("Please log out and sign in again.")))
        self.assertEqual(failing("You've hit your usage limit.").status, 429)
        # Planaby enseña 401 y 403 como «la clave no vale», y aquí no es eso.
        self.assertEqual(failing("401 Unauthorized").status, 502)
        with self.assertRaises(ia.Failure):
            ia.read([], False)

    def test_everything_but_the_search_is_off(self):
        for searches in (True, False):
            command = ia.command(Path("x"), searches)
            self.assertIn(f'web_search="{"live" if searches else "disabled"}"', command)
            for needed in ["--ephemeral", "read-only", "features.shell_tool=false", "features.apps=false", "features.plugins=false"]:
                self.assertIn(needed, command)


class Serving(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), ia.handler(TOKEN))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def ask(self, path, body=None, token=TOKEN):
        request = urllib.request.Request(
            f"http://127.0.0.1:{self.server.server_port}{path}", headers={"Authorization": f"Bearer {token}"},
            data=body if body is None or isinstance(body, bytes) else json.dumps(body).encode(),
        )
        try:
            with urllib.request.urlopen(request) as reply:
                return reply.status, json.load(reply)
        except urllib.error.HTTPError as error:
            with error:
                return error.code, json.load(error)

    def test_nobody_enters_without_the_key(self):
        with mock.patch.object(ia, "run") as run:
            for token in ["", "otra", TOKEN + "x"]:
                self.assertEqual(self.ask("/v1/models", token=token)[0], 401)
                self.assertEqual(self.ask("/v1/chat/completions", {"messages": [{}]}, token=token)[0], 401)
            run.assert_not_called()
        self.assertEqual(self.ask("/v1/models")[1]["data"][0]["id"], "codex")

    def test_searching_and_acting_never_go_together(self):
        asked = {"messages": [{"role": "user", "content": "Hola"}], "web_search_options": {}}
        with mock.patch.object(ia, "run", return_value=({"texto": "Hola"}, set())) as run:
            self.assertEqual(self.ask("/v1/chat/completions", asked)[1]["choices"][0]["message"]["content"], "Hola")
            self.assertTrue(run.call_args.args[2])
            self.ask("/v1/chat/completions", asked | {"tools": [TOOL]})
            self.assertFalse(run.call_args.args[2])

    def test_bad_requests_are_refused(self):
        for body in [b"no", b"[]", b"{}", {"messages": ["x"]}, {"messages": [{}], "tools": [{}]}]:
            self.assertEqual(self.ask("/v1/chat/completions", body)[0], 400)
        self.assertEqual(self.ask("/otra")[0], 404)


if __name__ == "__main__":
    unittest.main()
