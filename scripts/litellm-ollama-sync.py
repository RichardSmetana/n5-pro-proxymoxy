#!/usr/bin/python3
"""Add new Ollama chat models to the local LiteLLM proxy."""

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

LITELLM = "http://127.0.0.1:4000"

ALIASES = {
    "hf.co/mradermacher/Josiefied-Qwen3-8B-abliterated-v1-GGUF:latest":
        "josiefied-qwen3:8b"
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    ollama_url = os.environ.get("OLLAMA_BASE_URL", "").rstrip("/")
    master_key = os.environ.get("LITELLM_MASTER_KEY")
    if not ollama_url.startswith(("http://", "https://")):
        sys.exit("FEHLER: OLLAMA_BASE_URL fehlt oder ist ungültig")
    if not master_key:
        sys.exit("FEHLER: LITELLM_MASTER_KEY fehlt")

    def request(url, data=None, auth=False):
        headers = {"Accept": "application/json"}
        if auth:
            headers["Authorization"] = "Bearer " + master_key
        body = None
        if data is not None:
            headers["Content-Type"] = "application/json"
            body = json.dumps(data).encode("utf-8")
        req = urllib.request.Request(url, data=body, headers=headers)
        with urllib.request.urlopen(req, timeout=30) as response:
            return json.load(response)

    print("=== Ollama → LiteLLM Synchronisation ===")
    if args.dry_run:
        print("TESTMODUS: Keine Änderungen")

    ollama = request(ollama_url + "/api/tags")
    if not isinstance(ollama.get("models"), list):
        raise ValueError("Ungültige Ollama-Antwort")
    models = sorted({
        item["name"] for item in ollama["models"]
        if isinstance(item.get("name"), str) and item["name"].strip()
    })
    print(f"Ollama-Modelle: {len(models)}")
    if not models:
        print("Keine Modelle gefunden. Keine Änderungen.")
        return 0

    result = request(LITELLM + "/model/info", auth=True)
    if not isinstance(result.get("data"), list):
        raise ValueError("Ungültige LiteLLM-Antwort")

    existing = set()
    backends = set()
    for item in result["data"]:
        existing.add(item["model_name"])
        backend = (item.get("litellm_params") or {}).get("model")
        if backend:
            backends.add(backend)
    print(f"LiteLLM-Modelle: {len(existing)}")

    added = skipped = errors = 0
    for model in models:
        name = ALIASES.get(model, model)
        backend = "ollama_chat/" + model
        if (name in existing or model in existing or backend in backends
                or "ollama/" + model in backends):
            print(f"[VORHANDEN] {name}")
            skipped += 1
            continue

        payload = {
            "model_name": name,
            "litellm_params": {
                "model": backend,
                "api_base": ollama_url,
                "timeout": 300,
            },
        }
        if args.dry_run:
            print(f"[WÜRDE HINZUFÜGEN] {name}")
            added += 1
            continue

        try:
            request(LITELLM + "/model/new", data=payload, auth=True)
        except urllib.error.HTTPError as error:
            print(f"[FEHLER] {name}: HTTP {error.code}")
            errors += 1
            continue

        print(f"[HINZUGEFÜGT] {name}")
        existing.add(name)
        backends.add(backend)
        added += 1

    print(f"Neu: {added} | Vorhanden: {skipped} | Fehler: {errors}")
    return 1 if errors else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"ABBRUCH: {error}", file=sys.stderr)
        sys.exit(1)
