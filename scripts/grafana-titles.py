#!/usr/bin/env python3
"""Titres Grafana en ASCII seulement (dashboard, panels, rows).

Grafana envoie le titre du dashboard et du panel dans les en-têtes HTTP
X-Dashboard-Title / X-Panel-Title de chaque requête de données. Le proxy des ports
Codespaces (*.app.github.dev) rejette les en-têtes non ASCII (400 vide) : les panels
restent vides alors que Grafana et Prometheus fonctionnent. Grafana, lui, les accepte.

Usage : python3 scripts/grafana-titles.py [dossier]  (défaut : observability/grafana/dashboards)
"""
import json
import pathlib
import sys


def titles(node, path="$"):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "title" and isinstance(value, str):
                yield path, value
            yield from titles(value, f"{path}.{key}")
    elif isinstance(node, list):
        for i, value in enumerate(node):
            yield from titles(value, f"{path}[{i}]")


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "observability/grafana/dashboards")
    bad = 0
    for f in sorted(root.rglob("*.json")):
        for path, title in titles(json.loads(f.read_text(encoding="utf-8"))):
            if not title.isascii():
                print(f"{f}: {path} = {title!r} : retirez les accents (é → e, à → a…)")
                bad += 1
    if bad:
        print("Les titres non ASCII cassent les panels derrière le proxy Codespaces (voir docs/DEPANNAGE.md).")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
