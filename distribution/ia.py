#!/usr/bin/env python3
"""Puente entre Planaby y Codex: habla como OpenAI (/v1/models y /v1/chat/completions) y por dentro
llama a `codex exec` con la sesión de ChatGPT de este servidor.

Para una sola persona, la dueña de esa sesión. No guarda conversaciones (Planaby manda lo que hace
falta en cada petición) y no las escribe en el registro. Codex solo puede contestar o buscar: si usa
cualquier otra herramienta, se corta.
"""
import hmac
import json
import os
import subprocess
import sys
import tempfile
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

PORT = int(os.environ.get("PLANABY_IA_PORT", "4517"))
TOKEN_FILE = Path(os.environ.get("PLANABY_IA_TOKEN_FILE", "/etc/planaby-ia/clave"))
CODEX = os.environ.get("PLANABY_IA_CODEX", "codex")
MODEL = "codex"
MAX_BODY = 1_000_000
# Planaby espera 120 s: hay que contestar antes.
WAIT_SECONDS = 15
CODEX_SECONDS = 90

# Sin esto, Codex trae cientos de herramientas: terminal, navegador y los conectores de la cuenta de ChatGPT.
OFF = [
    "shell_tool", "unified_exec", "shell_snapshot", "apps", "plugins", "remote_plugin", "plugin_sharing", "hooks", "goals",
    "multi_agent", "image_generation", "view_image", "browser_use", "browser_use_external", "browser_use_full_cdp_access",
    "in_app_browser", "computer_use", "skill_search", "skill_mcp_dependency_install", "tool_suggest", "workspace_dependencies",
]
ALLOWED_ITEMS = {"agent_message", "reasoning", "error", "todo_list"}


def allowed(item, searches):
    """Si es normal que salga en una respuesta. La búsqueda llega dentro de un `tool_call` de «exec»."""
    kind = item.get("type")
    if searches and (kind == "web_search" or (kind == "tool_call" and item.get("tool") == "exec")):
        return True
    return not kind or kind in ALLOWED_ITEMS


# shortcut: una pregunta a la vez, que es una sola persona; si la usan más, una cola.
busy = threading.Lock()


class Failure(Exception):
    def __init__(self, message, status=502):
        super().__init__(message)
        self.status = status


def schema(tools):
    """Lo que tiene que devolver Codex: un texto y lo que pide, o un texto y sus páginas."""
    def thing(fields):
        return {"type": "object", "additionalProperties": False, "required": list(fields), "properties": fields}

    text = {"type": "string"}
    if tools:
        names = [tool["name"] for tool in tools]
        call = thing({"nombre": {"type": "string", "enum": names}, "argumentos": text})
        return thing({"texto": text, "llamadas": {"type": "array", "items": call}})
    return thing({"texto": text, "fuentes": {"type": "array", "items": thing({"titulo": text, "url": text})}})


def instructions(messages, tools, searches):
    parts = [message["content"] for message in messages if message.get("role") == "system" and message.get("content")]
    parts.append("Te llega la conversación en JSON. Contesta solo a lo último, en «texto», sin formato Markdown.")
    if tools:
        parts.append(
            "Herramientas de Planaby, que no son tuyas: para usar una, ponla en «llamadas» con su nombre y sus argumentos como un "
            "objeto JSON escrito en texto, y deja «texto» vacío. Planaby la usa y te devuelve el resultado. Puedes pedir varias a "
            "la vez. Si no hace falta ninguna, «llamadas» va vacía y contestas en «texto», que entonces nunca va vacío: tampoco "
            "cuando Planaby ya ha recibido lo que le has pedido.\n" + json.dumps(tools, ensure_ascii=False)
        )
    elif searches:
        parts.append("Busca en internet antes de contestar y pon en «fuentes» las páginas en las que te apoyas, tres como mucho.")
    else:
        parts.append("No tienes internet: «fuentes» va vacía.")
    return "\n\n".join(parts)


def command(folder, searches):
    options = ["-c", f"web_search={json.dumps('live' if searches else 'disabled')}", "-c", 'model_reasoning_effort="low"',
               "-c", f"model_instructions_file={json.dumps(str(folder / 'instrucciones.md'))}"]
    for feature in OFF:
        options += ["-c", f"features.{feature}=false"]
    return [CODEX, "exec", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--json",
            "--sandbox", "read-only", "--cd", str(folder / "vacio"), "--output-schema", str(folder / "esquema.json"), *options, "-"]


def explain(message):
    low = message.lower()
    if "sign in" in low or "log in" in low or "401" in low:
        return Failure("La sesión de ChatGPT del servidor ha caducado. Hay que volver a entrar en Codex allí.")
    if "usage limit" in low or "rate limit" in low or "429" in low:
        return Failure("Has llegado al límite de tu plan de ChatGPT.", 429)
    return Failure("Codex ha fallado en el servidor.")


def run(messages, tools, searches):
    """Lo que contesta Codex, ya leído, y las webs que ha visto."""
    talk = json.dumps([message for message in messages if message.get("role") != "system"], ensure_ascii=False)
    with tempfile.TemporaryDirectory(prefix="planaby-ia-") as name:
        folder = Path(name)
        (folder / "vacio").mkdir()
        (folder / "instrucciones.md").write_text(instructions(messages, tools, searches), encoding="utf-8")
        (folder / "esquema.json").write_text(json.dumps(schema(tools)), encoding="utf-8")
        (folder / "pregunta.json").write_text(talk, encoding="utf-8")
        with open(folder / "pregunta.json", encoding="utf-8") as question:
            process = subprocess.Popen(command(folder, searches), stdin=question, stdout=subprocess.PIPE,
                                       stderr=subprocess.DEVNULL, encoding="utf-8", errors="replace")
        late = threading.Event()
        timer = threading.Timer(CODEX_SECONDS, lambda: (late.set(), process.kill()))
        timer.start()
        try:
            return read(process.stdout, searches)
        except Failure:
            if late.is_set():
                raise Failure("Ha tardado demasiado. Prueba con una pregunta más corta.", 504) from None
            raise
        finally:
            timer.cancel()
            process.kill()
            process.wait()
            process.stdout.close()


def read(lines, searches):
    answer, problem, finished, sites = None, "", False, set()
    for line in lines:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        item = event.get("item") or {}
        kind = item.get("type")
        if not allowed(item, searches):
            print("Cortado: Codex ha intentado usar una herramienta que no debe", file=sys.stderr)
            raise Failure("He cortado la respuesta: la IA intentaba usar algo que no debe.")
        if event.get("type") == "item.completed" and kind == "agent_message":
            answer = item.get("text")
        if kind == "web_search":
            sites.add(None)
            sites.update(site(result.get("url")) for result in item.get("results") or [])
        if event.get("type") in ("error", "turn.failed"):
            problem = event.get("message") or (event.get("error") or {}).get("message") or "?"
        if event.get("type") == "turn.completed":
            finished, problem = True, ""
    # Sin `turn.completed` se ha quedado a medias: no vale, aunque ya hubiera contestado.
    if problem or answer is None or not finished:
        failure = explain(problem)
        # Lo que dice Codex puede llevar parte de la pregunta: al registro va solo el motivo.
        print(f"Codex no ha contestado: {failure}", file=sys.stderr)
        raise failure
    try:
        answer = json.loads(answer)
    except ValueError:
        raise Failure("Codex ha contestado algo que no se entiende.") from None
    return answer, sites


def site(url):
    try:
        return (urlsplit(url or "").hostname or "").removeprefix("www.")
    except ValueError:
        return ""


def message(answer, sites, tools):
    """El turno como lo escribe OpenAI. Lo que no está en la lista o no se entiende no llega a Planaby."""
    known = {tool["name"] for tool in tools}
    calls = []
    for call in answer.get("llamadas") or []:
        try:
            valid = call["nombre"] in known and isinstance(json.loads(call["argumentos"]), dict)
        except ValueError:
            valid = False
        if valid:
            calls.append({"id": f"c{uuid.uuid4().hex[:12]}", "type": "function",
                          "function": {"name": call["nombre"], "arguments": call["argumentos"]}})
    # En blanco y sin llamadas también vale: si ya había pedido los cambios, Planaby los enseña.
    turn = {"role": "assistant", "content": answer.get("texto") or ""}
    if calls:
        turn["tool_calls"] = calls
    # Solo páginas de webs que ha visto de verdad: las direcciones se las puede inventar.
    seen = sites - {None}
    pages = [page for page in answer.get("fuentes") or []
             if sites and site(page["url"]) and (not seen or site(page["url"]) in seen)]
    if pages:
        turn["annotations"] = [{"type": "url_citation", "url_citation": {"url": page["url"], "title": page["titulo"]}} for page in pages]
    return turn


def chat(body):
    messages = body.get("messages")
    if not isinstance(messages, list) or not messages or not all(isinstance(one, dict) for one in messages):
        raise Failure("Falta la conversación.", 400)
    try:
        tools = [{key: tool["function"][key] for key in ("name", "description", "parameters")} for tool in body.get("tools") or []]
    except (KeyError, TypeError):
        raise Failure("Las herramientas no se entienden.", 400) from None
    # Buscar o actuar, nunca a la vez: quien hace cambios no lee nada de internet.
    searches = not tools and "web_search_options" in body
    if not busy.acquire(timeout=WAIT_SECONDS):
        raise Failure("Aún estoy con la pregunta de antes. Prueba en unos segundos.", 503)
    try:
        answer, sites = run(messages, tools, searches)
    finally:
        busy.release()
    turn = message(answer, sites, tools)
    reason = "tool_calls" if "tool_calls" in turn else "stop"
    return {"object": "chat.completion", "model": MODEL, "choices": [{"index": 0, "message": turn, "finish_reason": reason}]}


def handler(token):
    class Handler(BaseHTTPRequestHandler):
        timeout = 30

        def do_GET(self):
            self.answer(self.models)

        def do_POST(self):
            self.answer(self.completion)

        def models(self):
            if self.path != "/v1/models":
                raise Failure("Aquí no hay nada.", 404)
            return {"object": "list", "data": [{"id": MODEL, "object": "model"}]}

        def completion(self):
            if self.path != "/v1/chat/completions":
                raise Failure("Aquí no hay nada.", 404)
            try:
                length = int(self.headers.get("Content-Length", ""))
            except ValueError:
                raise Failure("Falta el tamaño.", 411) from None
            if not 0 < length <= MAX_BODY:
                raise Failure("Es demasiado largo.", 413)
            try:
                body = json.loads(self.rfile.read(length))
            except ValueError:
                body = None
            if not isinstance(body, dict):
                raise Failure("No se entiende la petición.", 400)
            return chat(body)

        def answer(self, work):
            status = 200
            try:
                given = self.headers.get("Authorization", "").encode()
                if not hmac.compare_digest(given, b"Bearer " + token.encode()):
                    raise Failure("Clave incorrecta.", 401)
                result = work()
            except Failure as failure:
                status, result = failure.status, {"error": {"message": str(failure)}}
            except Exception as error:  # Sin detalles hacia fuera; en el registro, solo el tipo.
                print(f"Error interno: {type(error).__name__}", file=sys.stderr)
                status, result = 500, {"error": {"message": "El puente ha fallado en el servidor."}}
            data = json.dumps(result, ensure_ascii=False).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

    return Handler


def main():
    token = TOKEN_FILE.read_text(encoding="utf-8").strip()
    if len(token) < 32:
        sys.exit("La clave tiene que tener 32 caracteres o más.")
    # Solo desde el propio servidor: hacia fuera lo saca `tailscale serve`, con https.
    ThreadingHTTPServer(("127.0.0.1", PORT), handler(token)).serve_forever()


if __name__ == "__main__":
    main()
