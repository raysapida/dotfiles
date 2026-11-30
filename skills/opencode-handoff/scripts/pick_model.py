#!/usr/bin/env python3
"""Recommend the handoff model for right now, from Ollama Cloud's peak hours.

usage: pick_model.py [--near-limit] [--json]

Ollama Cloud bills some DeepSeek models at half price off-peak. Off-peak is
outside 12:00-18:00 UTC on weekdays, and all day on weekends (ollama.com/pricing,
checked 2026-11-22). The rule (owner's choice, updated 2026-11-29):
  off-peak     -> DeepSeek V4 Pro (half price, fast, faithful)
  peak         -> Inkling 2 Small (cheapest at any hour; DeepSeek at full price costs more)
  --near-limit -> Inkling 2 Small (same reason) when the Ollama Cloud usage limit is close:
                  the user says so, or a recent run ended with "reached your session usage limit".
GLM-5.3 is used only when the user asks for it by name. Why: across the handoff history,
GLM-5.3's runs cost only ~1.4x less than the same tokens on Claude Opus 5.5 (and more than
on Sonnet 5.5), while DeepSeek V4 Pro and Inkling 2 Small were ~9x cheaper than Opus
(lessons/model-comparison.md, 2026-11-29).
Prints the recommended model first, then the alternative, and why.
"""
import datetime
import json
import sys

DEEPSEEK = "ollama-cloud/deepseek-v4-pro"
GLM = "ollama-cloud/glm-5.3"  # on request only
INKLING = "ollama-cloud/inkling-2-small"
PEAK_START, PEAK_END = 12, 18  # UTC hours, weekdays only


def main():
    now = datetime.datetime.now(datetime.timezone.utc)
    weekend = now.weekday() >= 5
    peak = not weekend and PEAK_START <= now.hour < PEAK_END
    if peak:
        rec, alt = INKLING, DEEPSEEK
        ends = now.replace(hour=PEAK_END, minute=0, second=0, microsecond=0)
        why = (f"peak hours (weekday {PEAK_START}:00-{PEAK_END}:00 UTC): Inkling 2 Small is the "
               f"cheapest; DeepSeek is half price again in {int((ends - now).total_seconds() // 60)} min")
    else:
        rec, alt = DEEPSEEK, INKLING
        why = "off-peak (weekend)" if weekend else "off-peak (outside weekday 12:00-18:00 UTC)"
        why += ": DeepSeek V4 Pro is half price"
    if "--near-limit" in sys.argv:
        rec, alt = INKLING, DEEPSEEK
        why = ("close to the Ollama Cloud usage limit: Inkling 2 Small is the cheapest at any hour "
               f"(otherwise: {why})")
    if "--json" in sys.argv:
        print(json.dumps({"recommended": rec, "alternatives": [alt], "on_request_only": [GLM],
                          "peak": peak, "utc": now.isoformat(timespec="minutes"), "why": why}))
    else:
        print(f"recommended: {rec}\nalternative: {alt}\non request only: {GLM}\n"
              f"why: {why} (now {now:%a %H:%M} UTC)")


if __name__ == "__main__":
    main()
