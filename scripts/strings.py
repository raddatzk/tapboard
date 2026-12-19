#!/usr/bin/env python3
"""Keeps App/Localizable.xcstrings in step with the code (CONCEPT.md roadmap: Localization).

The app's texts: every literal the compiler extracts from the app target (SwiftUI views,
String(localized:), LocalizedStringKey) plus String(localized: "…") in the package's sources, which
Xcode builds without extracting. English is the source; every other language in the catalog must
translate every key.

  strings.py update [stringsdata-dir]   add new keys, drop vanished ones, keep translations
  strings.py check  [stringsdata-dir]   fail on new or vanished keys or missing translations
  strings.py missing <lang>             print keys without a translation as JSON, to translate
  strings.py import <lang> <file.json>  take translations from {key: text}
"""
import glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "App", "Localizable.xcstrings")
LANGUAGES = ["de"]
PACKAGE_LITERAL = re.compile(r'String\(localized: "((?:[^"\\]|\\.)*)"')


def default_stringsdata():
    found = glob.glob(os.path.expanduser(
        "~/Library/Developer/Xcode/DerivedData/tapboard-*/Build/Intermediates.noindex/tapboard.build/*/tapboard.build/Objects-normal/*"))
    if not found:
        sys.exit("no stringsdata: run `make build` first")
    return max(found, key=os.path.getmtime)


def code_keys(folder):
    keys = {}
    for path in glob.glob(os.path.join(folder, "*.stringsdata")):
        data = json.load(open(path))
        for entries in data["tables"].values():
            for entry in entries:
                keys.setdefault(entry["key"], entry.get("comment", ""))
    for path in glob.glob(os.path.join(ROOT, "Packages", "Tapboard", "Sources", "**", "*.swift"), recursive=True):
        for literal in PACKAGE_LITERAL.findall(open(path).read()):
            if "\\(" in literal:
                sys.exit(f"{path}: interpolation in a package string is not extracted: {literal}")
            keys.setdefault(literal.encode().decode("unicode_escape") if "\\" in literal else literal, "")
    keys.pop("", None)
    return keys


def load():
    if os.path.exists(CATALOG):
        return json.load(open(CATALOG))
    return {"sourceLanguage": "en", "strings": {}, "version": "1.0"}


def save(catalog):
    catalog["strings"] = dict(sorted(catalog["strings"].items(), key=lambda kv: kv[0].lower()))
    with open(CATALOG, "w") as f:
        json.dump(catalog, f, indent=2, ensure_ascii=False, separators=(",", " : "))
        f.write("\n")


def translated(entry, lang):
    unit = entry.get("localizations", {}).get(lang, {}).get("stringUnit")
    return unit is not None and unit.get("state") == "translated" and unit.get("value")


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    catalog = load()
    strings = catalog["strings"]
    if command == "missing":
        lang = sys.argv[2]
        print(json.dumps({k: "" for k, v in strings.items() if not translated(v, lang)},
                         indent=1, ensure_ascii=False))
        return
    if command == "import":
        lang, path = sys.argv[2], sys.argv[3]
        for key, text in json.load(open(path)).items():
            if key in strings and text:
                strings[key].setdefault("localizations", {})[lang] = {"stringUnit": {"state": "translated", "value": text}}
        save(catalog)
        return
    keys = code_keys(sys.argv[2] if len(sys.argv) > 2 else default_stringsdata())
    new = [k for k in keys if k not in strings]
    stale = [k for k in strings if k not in keys]
    missing = {lang: [k for k in keys if k in strings and not translated(strings[k], lang)] for lang in LANGUAGES}
    if command == "update":
        for key in new:
            strings[key] = {"comment": keys[key]} if keys[key] else {}
        for key in stale:
            del strings[key]  # gone from the code; git keeps the old translation
        save(catalog)
        print(f"{len(keys)} keys: {len(new)} new, {len(stale)} dropped; untranslated: "
              + ", ".join(f"{lang} {len(missing[lang]) + len(new)}" for lang in LANGUAGES))
        return
    problems = [f"new, run `make strings`: {k}" for k in new] + [f"gone from the code, run `make strings`: {k}" for k in stale]
    problems += [f"no {lang} translation: {k}" for lang in LANGUAGES for k in missing[lang]]
    for p in problems:
        print(p)
    if problems:
        sys.exit(1)
    print(f"{len(keys)} keys, all translated ({', '.join(LANGUAGES)})")


main()
