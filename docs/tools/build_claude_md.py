#!/usr/bin/env python3
"""docs/ 6개 문서를 합쳐 레포 루트 CLAUDE.md를 다시 만든다.

사용: python3 docs/tools/build_claude_md.py
머리말(0장)은 docs/tools/claude_md_header.md, 본문은 docs/{6개}.md(각 문서의 H1은 빼고 제목을 한 단계 내린다).
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
DOCS = [
    ("conventions", "1. 네이밍·공통 규약"),
    ("contracts", "2. 서비스 계약"),
    ("service-runtime-contract", "3. 서비스 실행 계약 (앱 ↔ 인프라)"),
    ("data-model", "4. 데이터 모델·DB 계약"),
    ("decisions", "5. 결정 요약 (ADR)"),
    ("repo-workflow", "6. 레포·브랜치·PR·CI"),
]


def demote(text: str) -> str:
    out, fenced = [], False
    for line in text.split("\n")[1:]:  # 문서 자신의 H1은 뺀다
        if line.startswith("```"):
            fenced = not fenced
        elif not fenced and line.startswith("#"):
            line = "#" + line
        out.append(line)
    return "\n".join(out)


def main() -> None:
    parts = [(ROOT / "docs/tools/claude_md_header.md").read_text().rstrip("\n") + "\n"]
    for name, title in DOCS:
        body = demote((ROOT / "docs" / f"{name}.md").read_text())
        parts.append(f"\n# {title} (`docs/{name}.md`)\n{body.rstrip()}\n\n---\n")
    (ROOT / "CLAUDE.md").write_text("".join(parts))


if __name__ == "__main__":
    main()
