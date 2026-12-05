"""한중 번역 품질 평가 (0단계 기술 검증).

llama-server 로 띄운 Hy-MT3 에 테스트 문장을 보내고,
  1) chrF 점수 (참고 번역이 있을 때),
  2) 숫자 누락 검사,
  3) 사람이 보는 블라인드 평가표 (Hy-MT3 vs 도우바오, 어느 쪽인지 숨김)
를 만든다. 결과는 poc/results/ 에 저장된다.

사용:
  .\\tools\\run-llama-server.ps1            (다른 창에서 서버 실행)
  poc\\.venv\\Scripts\\python poc\\eval_mt.py
  poc\\.venv\\Scripts\\python poc\\eval_mt.py --testset poc\\testsets\\my.csv --label 7B

도우바오 비교: 테스트셋 CSV 의 doubao 열에 도우바오 번역을 붙여 넣으면 평가표에 함께 들어간다.
앱(lib/core/prompt.dart)과 같은 프롬프트·파라미터를 쓴다.
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import random
import re
import time
from pathlib import Path

import requests

LANG_ZH = {"ko": "韩语", "zh": "中文", "en": "英语"}
LANG_EN = {"ko": "Korean", "zh": "Chinese", "en": "English"}
PARAMS = {"temperature": 0.7, "top_p": 0.6, "top_k": 20, "repeat_penalty": 1.05, "max_tokens": 4096}
ROOT = Path(__file__).resolve().parent


def build_prompt(text: str, src: str, tgt: str, glossary: list[tuple[str, str]] | None = None) -> str:
    zh = "zh" in (src, tgt)
    parts = []
    if glossary:
        parts.append("参考下面的翻译：\n" + "\n".join(f"{s} 翻译成 {t}" for s, t in glossary) + "\n")
    if zh:
        parts.append(f"将以下文本翻译为{LANG_ZH[tgt]}，注意只需要输出翻译后的结果，不要额外解释：\n")
    else:
        parts.append(
            f"Translate the following text into {LANG_EN[tgt]}. "
            "Note that you should only output the translated result without any additional explanation:\n"
        )
    parts.append(text)
    return "\n".join(parts)


def translate(server: str, prompt: str) -> tuple[str, float]:
    t0 = time.perf_counter()
    r = requests.post(
        server.rstrip("/") + "/v1/chat/completions",
        json={"messages": [{"role": "user", "content": prompt}], "stream": False, **PARAMS},
        timeout=300,
    )
    r.raise_for_status()
    out = r.json()["choices"][0]["message"]["content"]
    out = re.sub(r"<think>[\s\S]*?</think>", "", out).strip()
    return out, time.perf_counter() - t0


NUM = re.compile(r"\d+(?:[.,]\d+)*")


CN = re.compile("[零〇一二两三四五六七八九十百千万]+")
CN_DIGIT = dict(zip("零〇一二两三四五六七八九", [0, 0, 1, 2, 2, 3, 4, 5, 6, 7, 8, 9]))
CN_UNIT = {"十": 10, "百": 100, "千": 1000}


def parse_chinese(s: str) -> int:
    """한자 숫자 → 정수 (앱 lib/core/number_check.dart 와 같은 규칙)."""
    total = section = digit = 0
    for ch in s:
        if ch in CN_DIGIT:
            digit = CN_DIGIT[ch]
        elif ch in CN_UNIT:
            section += (digit or 1) * CN_UNIT[ch]
            digit = 0
        elif ch == "万":
            total += (section + digit) * 10000
            section = digit = 0
    return total + section + digit


def missing_numbers(src: str, out: str) -> list[str]:
    got = [n.replace(",", "") for n in NUM.findall(out)]
    for m in CN.findall(out):
        v = parse_chinese(m)
        got.append(str(v))
        if v and v % 10000 == 0:
            got.append(str(v // 10000))
    miss = []
    for n in (x.replace(",", "") for x in NUM.findall(src)):
        if n in got:
            got.remove(n)
        else:
            miss.append(n)
    return miss


def chrf(hyps: list[str], refs: list[str], tgt: str) -> float | None:
    pairs = [(h, r) for h, r in zip(hyps, refs) if r.strip()]
    if not pairs:
        return None
    from sacrebleu.metrics import CHRF

    return CHRF().corpus_score([h for h, _ in pairs], [[r for _, r in pairs]]).score


def write_blind_sheet(rows: list[dict], path: Path, seed: int = 7) -> None:
    """A/B 중 어느 쪽이 Hy-MT3 인지 숨긴 평가표. 정답 키는 별도 시트(숨김)."""
    from openpyxl import Workbook
    from openpyxl.styles import Alignment, Font

    rnd = random.Random(seed)
    wb = Workbook()
    ws = wb.active
    ws.title = "평가"
    head = ["번호", "원문", "번역 A", "번역 B", "더 나은 쪽 (A/B/같음)", "A 점수(1-5)", "B 점수(1-5)", "메모"]
    ws.append(head)
    key = wb.create_sheet("정답키")
    key.append(["번호", "A", "B"])
    for r in rows:
        cands = [("Hy-MT3", r["hymt"])]
        if r.get("doubao", "").strip():
            cands.append(("도우바오", r["doubao"]))
        rnd.shuffle(cands)
        a = cands[0]
        b = cands[1] if len(cands) > 1 else ("", "")
        ws.append([r["id"], r["source"], a[1], b[1], "", "", "", ""])
        key.append([r["id"], a[0], b[0]])
    key.sheet_state = "hidden"
    for c in ws[1]:
        c.font = Font(bold=True)
    for col, w in zip("ABCDEFGH", [6, 40, 40, 40, 14, 10, 10, 20]):
        ws.column_dimensions[col].width = w
    for row in ws.iter_rows(min_row=2):
        for c in row:
            c.alignment = Alignment(wrap_text=True, vertical="top")
    wb.save(path)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--testset", default=str(ROOT / "testsets" / "ko_zh_sample.csv"))
    ap.add_argument("--server", default="http://127.0.0.1:8080")
    ap.add_argument("--label", default="hymt3", help="결과 파일 이름에 붙일 표시 (예: 1.8B-Q4)")
    args = ap.parse_args()

    with open(args.testset, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))

    out_dir = ROOT / "results"
    out_dir.mkdir(exist_ok=True)
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M")
    base = out_dir / f"{stamp}_{args.label}"

    total = 0.0
    for i, r in enumerate(rows, 1):
        out, sec = translate(args.server, build_prompt(r["source"], r["src_lang"], r["tgt_lang"]))
        total += sec
        r["hymt"] = out
        r["seconds"] = f"{sec:.2f}"
        r["missing_numbers"] = " ".join(missing_numbers(r["source"], out))
        flag = "  ⚠ 숫자 " + r["missing_numbers"] if r["missing_numbers"] else ""
        print(f"[{i}/{len(rows)}] {sec:5.2f}s  {r['source']}\n           → {out}{flag}")

    with open(f"{base}.csv", "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    write_blind_sheet(rows, Path(f"{base}_blind.xlsx"))

    print("\n=== 요약 ===")
    for d in ("ko-zh", "zh-ko"):
        s, t = d.split("-")
        sub = [r for r in rows if r["src_lang"] == s and r["tgt_lang"] == t]
        if not sub:
            continue
        score = chrf([r["hymt"] for r in sub], [r["reference"] for r in sub], t)
        dsub = [r for r in sub if r.get("doubao", "").strip()]
        dscore = chrf([r["doubao"] for r in dsub], [r["reference"] for r in dsub], t) if dsub else None
        line = f"{d}: {len(sub)}문장  chrF Hy-MT3 = {score:.1f}" if score is not None else f"{d}: {len(sub)}문장"
        if dscore is not None:
            line += f"  /  도우바오 = {dscore:.1f} ({len(dsub)}문장)"
        print(line)
    bad = sum(1 for r in rows if r["missing_numbers"])
    print(f"숫자 누락: {bad}/{len(rows)}문장")
    print(f"평균 속도: {total / len(rows):.2f}초/문장")
    print(f"저장: {base}.csv, {base}_blind.xlsx")


if __name__ == "__main__":
    main()
