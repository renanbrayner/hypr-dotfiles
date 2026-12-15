#!/usr/bin/python3
"""hyprwhspr post_transcription_hook: LLM cleanup via CommandCode.

Reads the raw transcription on stdin. When the active dictation mode is
"clean", sends the text to the CommandCode OpenAI-compatible endpoint and
prints the cleaned text. In "raw" mode (or on any failure) prints nothing, so
hyprwhspr keeps/delivers the original transcription unchanged.
"""
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOME = Path.home()
KEY_FILE = HOME / ".config" / "hyprwhspr" / "cmdcode.key"
LOG_FILE = HOME / ".local" / "state" / "hyprwhspr" / "cleanup.log"
ENDPOINT = "https://api.commandcode.ai/provider/v1/chat/completions"
# Chosen after benchmarking CommandCode models for PT-BR/EN dictation cleanup:
# gpt-5.6-luna was the fastest consistently correct model (~1.4-1.6 s); the
# previous OpenAI model is the fallback if the primary fails or returns empty.
MODELS = ("gpt-5.6-luna", "gpt-5.6-sol")
CURL_MAX_TIME = 7  # seconds per model; hook timeout itself is 15 s

SYSTEM_PROMPT = """Você limpa textos ditados em português do Brasil ou em inglês. Devolva somente o texto final limpo, sem aspas, comentários ou explicações, no mesmo idioma do texto ditado.
- Corrija pontuação, maiúsculas, acentuação e erros óbvios de reconhecimento de fala.
- Remova hesitações ("hum", "né", "tipo", "ahn", "uh", "um") e repetições ("eu eu acho" -> "eu acho").
- Resolva autocorreções do falante mantendo apenas a versão final: "reunião terça, não, quarta" -> "reunião quarta"; "três, quer dizer, quatro" -> "quatro"; "manda pro João, digo, pra Maria" -> "manda para a Maria".
- Nunca resuma, traduza, responda ao conteúdo ou acrescente informação que não foi dita.
- Preserve nomes, números e termos técnicos como foram ditos."""


def runtime_dir() -> Path:
    xdg = os.environ.get("XDG_RUNTIME_DIR")
    if xdg:
        return Path(xdg) / "hyprwhspr"
    return Path(tempfile.gettempdir()) / f"hyprwhspr-{os.getuid()}"


def log(message: str) -> None:
    try:
        LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a", encoding="utf-8") as fh:
            fh.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {message}\n")
    except OSError:
        pass


def cleanup(text: str, key: str):
    for model in MODELS:
        payload = json.dumps({
            "model": model,
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": text},
            ],
            "temperature": 0,
            "max_tokens": 600,
        })
        started = time.monotonic()
        try:
            proc = subprocess.run(
                [
                    "curl", "-sS", "-m", str(CURL_MAX_TIME),
                    "-X", "POST", ENDPOINT,
                    "-H", f"Authorization: Bearer {key}",
                    "-H", "Content-Type: application/json",
                    "-d", payload,
                ],
                capture_output=True, text=True, timeout=CURL_MAX_TIME + 2,
            )
            elapsed = time.monotonic() - started
            if proc.returncode != 0:
                log(f"{model} curl failed ({proc.returncode}): {proc.stderr.strip()[:160]}")
                continue
            data = json.loads(proc.stdout)
            if isinstance(data, dict) and data.get("error"):
                err = data["error"]
                msg = err.get("message") if isinstance(err, dict) else str(err)
                log(f"{model} API error: {str(msg)[:160]}")
                continue
            content = (data["choices"][0]["message"].get("content") or "").strip()
            if not content:
                log(f"{model} returned empty content ({elapsed:.2f}s)")
                continue
            return model, content, elapsed
        except Exception as exc:  # noqa: BLE001 - never break dictation
            log(f"{model} exception: {exc}")
            continue
    return None


def main() -> int:
    text = sys.stdin.read().strip()
    if not text:
        return 0

    mode = "clean"
    try:
        mode = (runtime_dir() / "cleanup_mode").read_text(encoding="utf-8").strip() or "clean"
    except OSError:
        pass
    if mode != "clean":
        log(f"mode={mode}; skipping cleanup")
        return 0

    try:
        key = KEY_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        key = ""
    if not key:
        log("missing CommandCode key file; keeping raw text")
        return 0

    result = cleanup(text, key)
    if not result:
        log("cleanup unavailable; keeping raw text")
        return 0
    model, cleaned, elapsed = result
    log(f"cleaned via {model} in {elapsed:.2f}s")
    sys.stdout.write(cleaned)
    return 0


if __name__ == "__main__":
    sys.exit(main())
