"""Daily SystemVerilog Skill Agent.

Generates a structured daily SystemVerilog lesson using the Gemini API
(`google-genai` Interactions API + Pydantic structured output), saves the
`.sv` files, optionally verifies compilation with Icarus Verilog (`iverilog`)
in a Generate -> Verify -> Fix retry loop, emails the formatted lesson via
Gmail SMTP, and tracks progress in `progress.json`.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import re
import shutil
import smtplib
import subprocess
import tempfile
from datetime import datetime, timezone
from email.message import EmailMessage
from pathlib import Path
from typing import List, Optional

from dotenv import load_dotenv
from google import genai
from pydantic import BaseModel, Field

BASE_DIR = Path(__file__).resolve().parent
ROADMAP_PATH = BASE_DIR / "roadmap.json"
PROGRESS_PATH = BASE_DIR / "progress.json"
LESSONS_DIR = BASE_DIR / "lessons"

DEFAULT_MODEL = "gemini-helium"
MAX_VERIFY_RETRIES = 2


class DailyLesson(BaseModel):
    """Structured schema returned by Gemini for one daily lesson."""

    title: str = Field(description="Short, clear lesson title.")
    level: str = Field(description="Beginner, Intermediate, or Advanced.")
    concept_summary: str = Field(
        description="Concise explanation of the concept in 1-3 short paragraphs."
    )
    rtl_filename: str = Field(
        description="Simple filename ending in .sv (no folders), e.g. mux2to1.sv."
    )
    rtl_code: str = Field(
        description="Clean, well-commented SystemVerilog design or example code."
    )
    tb_filename: str = Field(
        description="Simple filename ending in .sv (no folders), e.g. tb_mux2to1.sv."
    )
    tb_code: str = Field(
        description="Self-checking SystemVerilog testbench ending cleanly with $finish."
    )
    key_takeaways: List[str] = Field(
        description="3 to 5 crisp bullet-point takeaways or common mistakes to avoid."
    )
    interview_question: str = Field(
        description="One realistic VLSI/verification interview question on today's topic."
    )
    previous_answer: Optional[str] = Field(
        default=None,
        description="Concise answer to yesterday's interview question, if one was provided.",
    )


def load_json(path: Path) -> dict | list:
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def save_json(path: Path, data: dict | list) -> None:
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def slugify(text: str) -> str:
    slug = re.sub(r"[^a-zA-Z0-9]+", "_", text.strip().lower()).strip("_")
    return slug[:40] or "lesson"


def sanitize_sv_filename(filename: str, fallback: str) -> str:
    name = Path(filename.strip()).name
    name = re.sub(r"[^a-zA-Z0-9_.-]", "_", name)
    if not name.endswith(".sv"):
        name = fallback
    return name or fallback


def pick_topic(roadmap: list[dict], progress: dict) -> dict:
    """Return today's topic from roadmap, or a bonus topic after Day 30."""
    current_day = int(progress.get("current_day", 1))
    for item in roadmap:
        if int(item["day"]) == current_day:
            return item

    # After completing the 30-day roadmap, continue with fresh advanced topics
    recent = ", ".join(progress.get("completed_days", [])[-10:])
    return {
        "day": current_day,
        "level": "Advanced",
        "topic": (
            f"Bonus Day {current_day}: Practical SystemVerilog RTL/Verification "
            f"Interview Pattern (do not repeat recent topics: {recent or 'none'})"
        ),
        "verify_compile": True,
    }


def build_system_instruction(verify_compile: bool) -> str:
    compat_note = (
        "CRITICAL: The RTL and testbench WILL be compiled with `iverilog -g2012` "
        "and simulated with `vvp`. Stick strictly to SystemVerilog-2012 features "
        "supported by Icarus Verilog (no UVM, no covergroup, no classes, no "
        "concurrent SVA `property`/`assert property`, no `always_comb` edge-case "
        "quirks that fail in older Icarus; use standard `logic`, `always_ff`, "
        "`always_comb`, `interface`, `typedef enum`, and immediate `assert` or "
        "explicit `if (...) $error(...)` checks). Always end the testbench with `$finish;`."
        if verify_compile
        else (
            "Use clean, industry-standard SystemVerilog / UVM syntax suitable for "
            "commercial simulators (VCS/Questa/Xcelium). Keep code focused, readable, "
            "and ready to study."
        )
    )
    return (
        "You are a senior VLSI Design & Verification mentor teaching one focused "
        "SystemVerilog lesson every morning at 7:00 AM. "
        "Write accurate, idiomatic, synthesizable RTL where applicable, plus a "
        "clear self-checking testbench with meaningful comments. "
        "Keep explanations beginner-friendly yet interview-ready. "
        f"{compat_note}"
    )


def call_gemini(
    client: genai.Client,
    model: str,
    system_instruction: str,
    prompt: str,
) -> DailyLesson:
    interaction = client.interactions.create(
        model=model,
        system_instruction=system_instruction,
        input=prompt,
        response_format={
            "type": "text",
            "mime_type": "application/json",
            "schema": DailyLesson.model_json_schema(),
        },
        store=False,
    )
    if not interaction.output_text:
        raise RuntimeError("Gemini returned an empty response.")
    return DailyLesson.model_validate_json(interaction.output_text)


def verify_with_iverilog(
    rtl_path: Path, tb_path: Path
) -> tuple[str, str]:
    """Compile (and briefly run) the SystemVerilog files with Icarus Verilog."""
    iverilog = shutil.which("iverilog")
    if not iverilog:
        return "skipped", "iverilog is not installed in this environment."

    with tempfile.TemporaryDirectory() as tmpdir:
        sim_out = Path(tmpdir) / "sim.vvp"
        compile_proc = subprocess.run(
            [iverilog, "-g2012", "-o", str(sim_out), str(rtl_path), str(tb_path)],
            capture_output=True,
            text=True,
            timeout=30,
        )
        if compile_proc.returncode != 0:
            err = (compile_proc.stderr or compile_proc.stdout).strip()
            return "failed", f"Compile error:\n{err}"

        vvp = shutil.which("vvp")
        if vvp:
            try:
                run_proc = subprocess.run(
                    [vvp, str(sim_out)],
                    capture_output=True,
                    text=True,
                    timeout=10,
                )
            except subprocess.TimeoutExpired:
                return "failed", "Simulation timed out (missing `$finish;`?)."
            if run_proc.returncode != 0:
                err = (run_proc.stderr or run_proc.stdout).strip()
                return "failed", f"Simulation failed:\n{err}"
            summary = run_proc.stdout.strip().splitlines()[-3:]
            return "passed", " | ".join(summary) if summary else "Compiled & simulated cleanly."

    return "passed", "Compiled cleanly with iverilog -g2012."


def save_lesson_files(day: int, lesson: DailyLesson) -> tuple[Path, Path, Path]:
    """Save rtl.sv, tb.sv, and lesson.md inside lessons/day_XX_<slug>/."""
    folder = LESSONS_DIR / f"day_{day:02d}_{slugify(lesson.title)}"
    folder.mkdir(parents=True, exist_ok=True)

    rtl_name = sanitize_sv_filename(lesson.rtl_filename, "design.sv")
    tb_name = sanitize_sv_filename(lesson.tb_filename, "tb_design.sv")
    if tb_name == rtl_name:
        tb_name = f"tb_{rtl_name}"

    rtl_path = folder / rtl_name
    tb_path = folder / tb_name
    md_path = folder / "lesson.md"

    rtl_path.write_text(lesson.rtl_code.rstrip() + "\n", encoding="utf-8")
    tb_path.write_text(lesson.tb_code.rstrip() + "\n", encoding="utf-8")

    takeaways_md = "\n".join(f"- {item}" for item in lesson.key_takeaways)
    prev_block = (
        f"## Yesterday's Interview Question — Answer\n\n{lesson.previous_answer}\n\n"
        if lesson.previous_answer
        else ""
    )
    md_content = (
        f"# Day {day}: {lesson.title}\n\n"
        f"**Level:** {lesson.level}\n\n"
        f"{prev_block}"
        f"## Concept Summary\n\n{lesson.concept_summary}\n\n"
        f"## Design / Example (`{rtl_name}`)\n\n```systemverilog\n{lesson.rtl_code.rstrip()}\n```\n\n"
        f"## Testbench (`{tb_name}`)\n\n```systemverilog\n{lesson.tb_code.rstrip()}\n```\n\n"
        f"## Key Takeaways\n\n{takeaways_md}\n\n"
        f"## Today's Interview Question\n\n{lesson.interview_question}\n"
    )
    md_path.write_text(md_content, encoding="utf-8")
    return rtl_path, tb_path, md_path


def render_plain_text(
    day: int, lesson: DailyLesson, verify_status: str, verify_detail: str
) -> str:
    lines = [
        f"DAY {day} — {lesson.title} ({lesson.level})",
        "=" * 60,
        f"Verification status: {verify_status.upper()} ({verify_detail})",
        "",
    ]
    if lesson.previous_answer:
        lines.extend(["YESTERDAY'S ANSWER:", lesson.previous_answer, ""])
    lines.extend(
        [
            "CONCEPT SUMMARY:",
            lesson.concept_summary,
            "",
            f"CODE ({lesson.rtl_filename}):",
            lesson.rtl_code.rstrip(),
            "",
            f"TESTBENCH ({lesson.tb_filename}):",
            lesson.tb_code.rstrip(),
            "",
            "KEY TAKEAWAYS:",
            *[f"- {item}" for item in lesson.key_takeaways],
            "",
            "TODAY'S INTERVIEW QUESTION:",
            lesson.interview_question,
            "",
            "(The answer will be included in tomorrow's 7 AM email.)",
        ]
    )
    return "\n".join(lines)


def render_html(
    day: int, lesson: DailyLesson, verify_status: str, verify_detail: str
) -> str:
    esc = html.escape
    badge_colors = {
        "passed": ("#137333", "#e6f4ea"),
        "skipped": ("#5f6368", "#f1f3f4"),
        "failed": ("#b06000", "#fef7e0"),
    }
    fg, bg = badge_colors.get(verify_status, ("#5f6368", "#f1f3f4"))

    prev_html = ""
    if lesson.previous_answer:
        prev_html = f"""
        <div style="background:#f8f9fa;border-left:4px solid #1a73e8;padding:12px 16px;margin:16px 0;border-radius:4px;">
          <h3 style="margin:0 0 6px 0;color:#1a73e8;font-size:15px;">Yesterday's Interview Question — Answer</h3>
          <p style="margin:0;white-space:pre-wrap;">{esc(lesson.previous_answer)}</p>
        </div>
        """

    takeaways_html = "".join(
        f"<li style='margin-bottom:6px;'>{esc(item)}</li>"
        for item in lesson.key_takeaways
    )

    return f"""<!DOCTYPE html>
<html>
<body style="font-family:Arial,Helvetica,sans-serif;line-height:1.5;color:#202124;max-width:780px;margin:0 auto;padding:16px;">
  <div style="border-bottom:2px solid #1a73e8;padding-bottom:10px;margin-bottom:16px;">
    <div style="font-size:12px;color:#5f6368;text-transform:uppercase;letter-spacing:0.5px;">Daily SystemVerilog Skill Agent &bull; {esc(lesson.level)}</div>
    <h1 style="margin:4px 0 8px 0;font-size:22px;color:#202124;">Day {day}: {esc(lesson.title)}</h1>
    <span style="display:inline-block;padding:3px 10px;border-radius:12px;font-size:12px;font-weight:bold;color:{fg};background:{bg};">
      Compile Check: {esc(verify_status.upper())}
    </span>
    <span style="font-size:12px;color:#5f6368;margin-left:8px;">{esc(verify_detail)}</span>
  </div>

  {prev_html}

  <h2 style="font-size:17px;color:#202124;margin-top:20px;">Concept Summary</h2>
  <p style="white-space:pre-wrap;margin-top:6px;">{esc(lesson.concept_summary)}</p>

  <h2 style="font-size:17px;color:#202124;margin-top:20px;">Design / Example (<code>{esc(lesson.rtl_filename)}</code>)</h2>
  <pre style="background:#0f172a;color:#e2e8f0;padding:14px;border-radius:6px;overflow-x:auto;font-family:Consolas,Menlo,monospace;font-size:13px;line-height:1.4;"><code>{esc(lesson.rtl_code.rstrip())}</code></pre>

  <h2 style="font-size:17px;color:#202124;margin-top:20px;">Testbench (<code>{esc(lesson.tb_filename)}</code>)</h2>
  <pre style="background:#0f172a;color:#e2e8f0;padding:14px;border-radius:6px;overflow-x:auto;font-family:Consolas,Menlo,monospace;font-size:13px;line-height:1.4;"><code>{esc(lesson.tb_code.rstrip())}</code></pre>

  <h2 style="font-size:17px;color:#202124;margin-top:20px;">Key Takeaways</h2>
  <ul style="padding-left:20px;margin-top:6px;">{takeaways_html}</ul>

  <div style="background:#fef7e0;border-left:4px solid #f9ab00;padding:12px 16px;margin:20px 0;border-radius:4px;">
    <h3 style="margin:0 0 6px 0;color:#b06000;font-size:15px;">Today's Interview Question</h3>
    <p style="margin:0;white-space:pre-wrap;">{esc(lesson.interview_question)}</p>
    <p style="margin:8px 0 0 0;font-size:12px;color:#5f6368;">Answer arrives in tomorrow's 7:00 AM email.</p>
  </div>
</body>
</html>"""


def send_email(
    day: int,
    lesson: DailyLesson,
    rtl_path: Path,
    tb_path: Path,
    verify_status: str,
    verify_detail: str,
) -> None:
    gmail_address = os.environ.get("GMAIL_ADDRESS", "").strip()
    app_password = os.environ.get("GMAIL_APP_PASSWORD", "").replace(" ", "").strip()
    recipient = os.environ.get("RECIPIENT_EMAIL", "").strip() or gmail_address

    if not gmail_address or not app_password:
        raise RuntimeError(
            "Missing GMAIL_ADDRESS or GMAIL_APP_PASSWORD environment variables."
        )

    msg = EmailMessage()
    msg["Subject"] = f"[Day {day}] SystemVerilog: {lesson.title}"
    msg["From"] = gmail_address
    msg["To"] = recipient

    msg.set_content(render_plain_text(day, lesson, verify_status, verify_detail))
    msg.add_alternative(
        render_html(day, lesson, verify_status, verify_detail), subtype="html"
    )

    # Attach both .sv files so you can open or simulate them directly
    for path in (rtl_path, tb_path):
        msg.add_attachment(
            path.read_text(encoding="utf-8").encode("utf-8"),
            maintype="text",
            subtype="plain",
            filename=path.name,
        )

    with smtplib.SMTP_SSL("smtp.gmail.com", 465, timeout=30) as server:
        server.login(gmail_address, app_password)
        server.send_message(msg)


def generate_and_verify(
    client: genai.Client,
    model: str,
    topic_entry: dict,
    previous_question: Optional[str],
) -> tuple[DailyLesson, Path, Path, Path, str, str]:
    day = int(topic_entry["day"])
    level = topic_entry["level"]
    topic = topic_entry["topic"]
    should_verify = bool(topic_entry.get("verify_compile", False))

    system_instruction = build_system_instruction(should_verify)
    prev_prompt = (
        f"Yesterday's interview question (please provide a concise answer in `previous_answer`):\n"
        f"{previous_question}\n\n"
        if previous_question
        else "There was no previous interview question; set `previous_answer` to null.\n\n"
    )
    prompt = (
        f"Create Day {day} of a daily SystemVerilog learning email.\n"
        f"Level: {level}\n"
        f"Topic: {topic}\n\n"
        f"{prev_prompt}"
        "Keep the code concise (under ~80 lines per file), clean, and well-commented."
    )

    print(f"[Agent] Generating Day {day}: {topic} (model={model})")
    lesson = call_gemini(client, model, system_instruction, prompt)
    rtl_path, tb_path, md_path = save_lesson_files(day, lesson)

    if not should_verify:
        return (
            lesson,
            rtl_path,
            tb_path,
            md_path,
            "skipped",
            "Advanced SV/UVM topic (commercial simulator syntax).",
        )

    verify_status, verify_detail = verify_with_iverilog(rtl_path, tb_path)
    attempt = 0

    while verify_status == "failed" and attempt < MAX_VERIFY_RETRIES:
        attempt += 1
        print(f"[Agent] Verification failed; asking Gemini to fix (attempt {attempt}/{MAX_VERIFY_RETRIES})...")
        fix_prompt = (
            f"The SystemVerilog code for Day {day} ({topic}) failed verification.\n\n"
            f"Error output:\n{verify_detail}\n\n"
            f"Previous `{rtl_path.name}`:\n```systemverilog\n{lesson.rtl_code}\n```\n\n"
            f"Previous `{tb_path.name}`:\n```systemverilog\n{lesson.tb_code}\n```\n\n"
            "Fix the error(s) so both files compile cleanly with `iverilog -g2012` "
            "and simulate cleanly with `vvp` ending in `$finish;`. "
            "Return the complete updated lesson JSON."
        )
        lesson = call_gemini(client, model, system_instruction, fix_prompt)
        rtl_path, tb_path, md_path = save_lesson_files(day, lesson)
        verify_status, verify_detail = verify_with_iverilog(rtl_path, tb_path)

    return lesson, rtl_path, tb_path, md_path, verify_status, verify_detail


def main() -> None:
    parser = argparse.ArgumentParser(description="Daily SystemVerilog Skill Agent")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Generate and save the lesson locally without emailing or advancing progress.json.",
    )
    args = parser.parse_args()

    load_dotenv(BASE_DIR / ".env")

    if not os.environ.get("GEMINI_API_KEY"):
        raise RuntimeError("GEMINI_API_KEY is not set. Add it to .env or GitHub Secrets.")

    roadmap = load_json(ROADMAP_PATH)
    progress = load_json(PROGRESS_PATH)
    topic_entry = pick_topic(roadmap, progress)
    day = int(topic_entry["day"])
    model = os.environ.get("GEMINI_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL

    client = genai.Client()
    lesson, rtl_path, tb_path, md_path, verify_status, verify_detail = (
        generate_and_verify(
            client=client,
            model=model,
            topic_entry=topic_entry,
            previous_question=progress.get("last_question"),
        )
    )

    print(f"[Agent] Saved: {rtl_path.name}, {tb_path.name}, {md_path.name}")
    print(f"[Agent] Compile check: {verify_status} — {verify_detail}")

    if args.dry_run:
        print("[Agent] Dry run enabled: skipped email and did not update progress.json.")
        return

    send_email(day, lesson, rtl_path, tb_path, verify_status, verify_detail)
    print(f"[Agent] Email sent for Day {day}: {lesson.title}")

    completed = list(progress.get("completed_days", []))
    completed.append(f"Day {day}: {topic_entry['topic']}")
    progress.update(
        {
            "current_day": day + 1,
            "completed_days": completed,
            "last_topic": topic_entry["topic"],
            "last_question": lesson.interview_question,
            "last_run_utc": datetime.now(timezone.utc).isoformat(),
        }
    )
    save_json(PROGRESS_PATH, progress)
    print(f"[Agent] Updated progress.json -> next run is Day {day + 1}.")


if __name__ == "__main__":
    main()
