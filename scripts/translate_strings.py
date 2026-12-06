# /// script
# requires-python = ">=3.10"
# dependencies = ["anthropic>=2.17,<3", "pydantic>=2"]
# ///
"""Fill missing translations in Rum's String Catalogs with Claude.

Claude Haiku 5.5 translates every string a language is missing, in batches. With --review,
Claude Sonnet 5.5 then checks each new translation against the English and corrects it.
Placeholders such as %@ and %lld must come back unchanged, and product names stay in English;
a translation that breaks either is dropped and reported, never written.

Strings with plural or device variations are reported and left for a person. Both catalogs are
filled: the app's (Rum/) and RumKit's (error messages and renderer names); --catalog picks one.

    make translate                         # every language the catalog has, plus the defaults
    make translate ARGS="--languages de,fr --review"
    make translate ARGS="--dry-run"        # count what's missing; no API calls

Credentials: `ant auth login`, or set ANTHROPIC_API_KEY.
"""

from __future__ import annotations

import argparse
import collections
import json
import re
import sys
from pathlib import Path

import anthropic
from pydantic import BaseModel

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [
    ROOT / "Rum" / "Localizable.xcstrings",
    ROOT / "RumKit" / "Sources" / "RumKit" / "Resources" / "Localizable.xcstrings",
]
TRANSLATE_MODEL = "claude-haiku-5-5"
REVIEW_MODEL = "claude-sonnet-5-5"
BATCH_SIZE = 60

# Popular macOS languages, added to whatever the catalog already has.
DEFAULT_LANGUAGES = [
    "ar", "cs", "da", "de", "es", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "nb", "nl",
    "pl", "pt-BR", "pt-PT", "ro", "ru", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
]

# Names that stay as they are in every language.
GLOSSARY = [
    "Rum", "Wine", "Wine Manager", "Winetricks", "DXVK", "DXMT", "D3DMetal", "WineD3D", "WineMetalGL",
    "Metal", "OpenGL", "Vulkan", "MoltenVK", "Direct3D", "DirectX", "Rosetta", "CrossOver",
    "Game Porting Toolkit", "Gcenx", "Sikarugir", "Steam", "Homebrew", "GitHub", "Ko-fi", "macOS",
    "Windows", "Retina", "esync", "msync", "AVX",
]

FORMAT_SPECIFIER = re.compile(r"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:ll|l|h|hh|q|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA%]")


class Translation(BaseModel):
    id: str
    text: str


class TranslationBatch(BaseModel):
    translations: list[Translation]


def source_text(key: str, entry: dict) -> str:
    """The English text: the `en` localization if there is one, otherwise the key itself."""
    unit = entry.get("localizations", {}).get("en", {}).get("stringUnit")
    return unit["value"] if unit else key


def needs_translation(entry: dict, language: str) -> bool:
    localization = entry.get("localizations", {}).get(language)
    if localization is None:
        return True
    if "variations" in localization:
        return False
    unit = localization.get("stringUnit")
    return unit is None or unit.get("state") in {"new", "stale"}


def is_translatable(key: str, entry: dict) -> bool:
    if entry.get("shouldTranslate") is False or not key.strip():
        return False
    # A key with no letters (a symbol, a number, "%@") reads the same everywhere.
    return any(character.isalpha() for character in source_text(key, entry))


def has_variations(entry: dict) -> bool:
    english = entry.get("localizations", {}).get("en", {})
    return "variations" in english or "substitutions" in english


def placeholders_match(source: str, translation: str) -> bool:
    return collections.Counter(FORMAT_SPECIFIER.findall(source)) == collections.Counter(
        FORMAT_SPECIFIER.findall(translation)
    )


def glossary_kept(source: str, translation: str) -> bool:
    return all(term in translation for term in GLOSSARY if re.search(rf"\b{re.escape(term)}\b", source))


def instructions(language: str) -> str:
    return (
        f"You translate the interface of Rum, a macOS app that runs Windows games and apps with Wine, "
        f"from English into the language with code '{language}'. Write what a native macOS app in that "
        "language would show: Apple's terminology for menus, buttons and settings, short and plain, the "
        "same tone as the English. Keep every placeholder exactly as written (%@, %lld, %1$@, …), keep "
        "line breaks, and keep these names untranslated: " + ", ".join(GLOSSARY) + ". The `comment`, "
        "when present, says where the text appears. Return one translation per id, with the same ids."
    )


def translate_batch(client: anthropic.Anthropic, language: str, items: list[dict]) -> dict[str, str]:
    response = client.messages.parse(
        model=TRANSLATE_MODEL,
        max_tokens=16000,
        system=instructions(language),
        messages=[{"role": "user", "content": json.dumps(items, ensure_ascii=False)}],
        output_format=TranslationBatch,
    )
    if response.stop_reason == "refusal":
        print(f"  {language}: a batch of {len(items)} was declined; left untranslated", file=sys.stderr)
        return {}
    return {translation.id: translation.text for translation in response.parsed_output.translations}


def review_batch(client: anthropic.Anthropic, language: str, items: list[dict]) -> dict[str, str]:
    """Sonnet checks each translation and returns the corrected text (unchanged when it's right)."""
    response = client.beta.messages.parse(
        model=REVIEW_MODEL,
        max_tokens=16000,
        system=instructions(language)
        + " You are reviewing translations someone else made: for each id, return the translation "
        "as it should be, correcting meaning, terminology, tone or grammar, or unchanged if it's right.",
        messages=[{"role": "user", "content": json.dumps(items, ensure_ascii=False)}],
        output_format=TranslationBatch,
        # A declined request is re-run on a fallback model chosen for the refusal category.
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
    )
    if response.stop_reason == "refusal":
        print(f"  {language}: a review batch was declined; keeping the first translations", file=sys.stderr)
        return {}
    return {translation.id: translation.text for translation in response.parsed_output.translations}


def accepted(language: str, source: str, text: str | None) -> bool:
    if not text or not text.strip():
        return False
    if not placeholders_match(source, text):
        print(f"  {language}: placeholders changed, skipped: {source!r} -> {text!r}", file=sys.stderr)
        return False
    if not glossary_kept(source, text):
        print(f"  {language}: a product name was translated, skipped: {source!r} -> {text!r}", file=sys.stderr)
        return False
    return True


def dump_catalog(value, indent: int = 0) -> str:
    """JSON the way Xcode writes String Catalogs: 2-space indent, `" : "`, and `{\\n\\n}` when empty."""
    pad, inner = " " * indent, " " * (indent + 2)
    if isinstance(value, dict):
        if not value:
            return "{\n\n" + pad + "}"
        items = [f"{inner}{json.dumps(k, ensure_ascii=False)} : {dump_catalog(v, indent + 2)}" for k, v in value.items()]
        return "{\n" + ",\n".join(items) + "\n" + pad + "}"
    if isinstance(value, list):
        if not value:
            return "[\n\n" + pad + "]"
        return "[\n" + ",\n".join(inner + dump_catalog(v, indent + 2) for v in value) + "\n" + pad + "]"
    return json.dumps(value, ensure_ascii=False)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--catalog", type=Path, action="append", help="default: the app's and RumKit's")
    parser.add_argument("--languages", help="comma-separated codes; default: the catalog's plus popular ones")
    parser.add_argument("--review", action="store_true", help=f"have {REVIEW_MODEL} check new translations")
    parser.add_argument("--dry-run", action="store_true", help="report what's missing without calling the API")
    args = parser.parse_args()

    client = None if args.dry_run else anthropic.Anthropic()
    for path in args.catalog or CATALOGS:
        if len(args.catalog or CATALOGS) > 1:
            print(f"{path.relative_to(ROOT) if path.is_relative_to(ROOT) else path}:")
        if translate_catalog(path, args, client) != 0:
            return 1
    return 0


def translate_catalog(path: Path, args: argparse.Namespace, client: anthropic.Anthropic | None) -> int:
    raw = path.read_text(encoding="utf-8")
    catalog = json.loads(raw, object_pairs_hook=collections.OrderedDict)
    if dump_catalog(catalog) + ("\n" if raw.endswith("\n") else "") != raw:
        print(f"{path} isn't formatted the way Xcode writes it; open it in Xcode once first.", file=sys.stderr)
        return 1

    strings = catalog["strings"]
    existing = {language for entry in strings.values() for language in entry.get("localizations", {})}
    source_language = catalog.get("sourceLanguage", "en")
    languages = (
        [code.strip() for code in args.languages.split(",") if code.strip()]
        if args.languages
        else sorted((existing | set(DEFAULT_LANGUAGES)) - {source_language})
    )

    translatable = {key: entry for key, entry in strings.items() if is_translatable(key, entry)}
    with_variations = sorted(key for key, entry in translatable.items() if has_variations(entry))
    if with_variations:
        print(f"Skipping {len(with_variations)} strings with plural or device variations: {with_variations}")

    written = 0
    for language in languages:
        missing = [
            {"id": key, "source": source_text(key, entry), **({"comment": entry["comment"]} if "comment" in entry else {})}
            for key, entry in translatable.items()
            if key not in with_variations and needs_translation(entry, language)
        ]
        print(f"{language}: {len(missing)} missing")
        if args.dry_run or not missing:
            continue

        sources = {item["id"]: item["source"] for item in missing}
        results: dict[str, str] = {}
        for start in range(0, len(missing), BATCH_SIZE):
            batch = missing[start:start + BATCH_SIZE]
            for key, text in translate_batch(client, language, batch).items():
                if key in sources and accepted(language, sources[key], text):
                    results[key] = text

        if args.review and results:
            pending = [{"id": key, "source": sources[key], "translation": text} for key, text in results.items()]
            for start in range(0, len(pending), BATCH_SIZE):
                for key, text in review_batch(client, language, pending[start:start + BATCH_SIZE]).items():
                    if key in results and accepted(language, sources[key], text):
                        results[key] = text

        for key, text in results.items():
            strings[key].setdefault("localizations", {})[language] = {
                "stringUnit": {"state": "translated", "value": text}
            }
        written += len(results)
        print(f"  {language}: {len(results)} translated")

    if not args.dry_run and written:
        path.write_text(dump_catalog(catalog) + ("\n" if raw.endswith("\n") else ""), encoding="utf-8")
        print(f"Wrote {written} translations to {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
