# Daily SystemVerilog Skill Agent

An autonomous Python AI agent built with the **Google Gen AI SDK (`google-genai`)** and **GitHub Actions** that generates a structured SystemVerilog lesson every morning at **7:00 AM IST**, verifies compilable RTL/testbench code with **Icarus Verilog (`iverilog`)** in a self-fixing retry loop, saves the `.sv` files to GitHub, and emails you the formatted lesson.

## Architecture

```text
GitHub Actions (7:00 AM IST / 01:30 UTC)
        │
        ▼
  Read progress.json + roadmap.json
        │
        ▼
  Gemini API (Interactions API + Pydantic JSON schema)
        │
        ▼
  Self-Check Loop: iverilog -g2012 + vvp (up to 2 auto-fix retries)
        │
        ├──► Save lessons/day_XX_<topic>/{rtl.sv, tb.sv, lesson.md}
        ├──► Send HTML + plain-text email via Gmail SMTP (with .sv attachments)
        └──► Commit updated progress.json back to GitHub
```

## Features (What makes it an *agent*)
- **Persistent state (`progress.json`)**: Progresses from Day 1 (4-state vs 2-state logic) through Day 30 (UVM & protocols), remembers yesterday's interview question, and includes its answer in the next morning's email.
- **Structured output**: Uses Pydantic schema enforcement on Gemini's Interactions API (`gemini-helium`) so code, explanations, takeaways, and filenames are always reliable.
- **Tool-based self-verification (`Generate -> Verify -> Fix`)**: On RTL/design days, compiles and simulates the generated `.sv` files with `iverilog` + `vvp`. If there is a compile error, the agent feeds the exact error back to Gemini and retries (up to 2 times) before emailing.
- **Smart compatibility flag (`verify_compile`)**: Advanced verification topics (UVM, SVA properties, covergroups) skip `iverilog` automatically instead of causing false failures.
- **Zero hardcoded secrets**: API keys and Gmail App Password live in `.env` (local) or GitHub Secrets (cloud).

## Setup Guide (Step by Step)

### 1. Get your Gemini API key (free)
1. Go to **Google AI Studio**: https://aistudio.google.com/apikey
2. Click **Create API key** and copy it.

### 2. Create a Gmail App Password (NOT your normal password)
1. Go to your Google Account → **Security** → make sure **2-Step Verification** is ON.
2. Search for **App passwords** inside Google Account settings.
3. Create one named `SV Daily Agent` and copy the 16-character password.

### 3. Upload this folder to GitHub (recommended: Private repo)
1. Create a new repository on GitHub named `sv-daily-agent`.
2. Upload all files from this folder (including `.github/workflows/daily_sv_agent.yml`).

### 4. Add GitHub Secrets
In your repo, go to **Settings → Secrets and variables → Actions → New repository secret**, and add:
- `GEMINI_API_KEY` — your Gemini API key
- `GMAIL_ADDRESS` — your Gmail address
- `GMAIL_APP_PASSWORD` — the 16-character App Password
- `RECIPIENT_EMAIL` — where to receive the daily email (can be the same Gmail)

### 5. Test it immediately
1. Open the **Actions** tab in your GitHub repo.
2. Click **Daily SystemVerilog Agent** → **Run workflow** → **Run workflow**.
3. Wait ~1 minute—you'll receive **Day 1** in your email and see `lessons/day_01_.../` + updated `progress.json` committed to your repo!
4. After that, it runs automatically every morning at **7:00 AM IST** (`30 1 * * *` UTC). *(Note: GitHub Actions cron jobs can sometimes start a few minutes past 7:00 AM.)*

## Optional Local Test
```bash
pip install -r requirements.txt
cp .env.example .env   # then add your GEMINI_API_KEY
python agent.py --dry-run
```

## How to Explain This Project in an Interview
> *"I built an autonomous daily SystemVerilog mentor agent in Python using the Google Gen AI SDK (`google-genai`) and GitHub Actions. It reads persistent state from `progress.json`, selects the next topic from a 30-day RTL-to-UVM roadmap, and uses Pydantic structured output with Gemini to generate the concept, design, self-checking testbench, and an interview question. For Icarus Verilog–compatible topics, it executes a compile-and-simulate verification loop with `iverilog`/`vvp` and feeds any compiler errors back to Gemini to self-fix before emailing me the formatted lesson and `.sv` attachments every morning at 7 AM IST."*
