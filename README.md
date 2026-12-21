# ✨ Prism

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple) ![Free](https://img.shields.io/badge/price-free-brightgreen) ![License: MIT](https://img.shields.io/github/license/OmDesai1221/prism) ![Release](https://img.shields.io/github/v/release/OmDesai1221/prism) ![Downloads](https://img.shields.io/github/downloads/OmDesai1221/prism/total) ![Stars](https://img.shields.io/github/stars/OmDesai1221/prism?style=social)

**Rough idea in. Perfect prompt out.**

Prism is a tiny liquid-glass widget that lives on your Mac desktop. Type a messy idea, press ⌘↩, and in about 3 seconds you get a clean, structured, ready-to-paste prompt for ChatGPT, Claude, Gemini or any other AI — already copied to your clipboard.

It's free: it uses Google Gemini's free API tier, so there's no subscription and no per-prompt cost.

![Prism — rough idea in, perfect prompt out](docs/hero.png)

⭐ If Prism saves you time, a star helps others find it.

## Why Prism

- **Better answers from any AI.** Every prompt comes out in the same proven shape: Role, Context, Task (numbered steps), Constraints, Output format and Quality checks.
- **Lives on your desktop.** Sits on your wallpaper like a widget, stays out of the way, and pops up anywhere with **⌃⌥P**.
- **Matches your Mac.** Real Liquid Glass on macOS 26+, with a glow colour picked from your wallpaper.
- **Speak instead of typing** (macOS 26+). Click the mic or press **⌘D** and your words appear as you talk. Apple's speech recognition does this on your Mac.
- **Eight task modes**, each with its own animated background:

| Mode | Use it for |
| --- | --- |
| ✨ Auto | Anything — Prism works out the task type itself |
| `</>` Code | Writing or fixing code: language, inputs/outputs, edge cases, tests |
| ⚖️ Decide | Choosing between options: hypothesis-led comparison with a clear verdict |
| ⭐ Reviews | Checking whether a product's reviews are real or fake |
| 🔍 Research | Finding and comparing information with sources |
| ✏️ Write | Emails, posts and documents: audience, tone, length, structure |
| 📊 Analyze | Making sense of data or a problem: method, metrics, deliverable |
| 🔨 Build | Apps and projects: requirements, architecture, milestones |

![The eight modes](docs/modes.png)

- **Light.** About 30–40 MB of memory and ~0% CPU while idle. Animations run on the GPU and pause when the widget is covered.
- **Private.** Only the text in the box is sent, and only to Google Gemini when you press send. Your key is kept in your Mac's Keychain. No tracking, no analytics.

![A finished prompt, copied and ready to paste](docs/result.png)

## Install

You need macOS 13 or later.

### Install with Homebrew

```bash
brew install --cask omdesai1221/tap/prism
```

### Or build it from source

```bash
git clone https://github.com/OmDesai1221/prism.git
cd prism
./install.sh
```

The first time, macOS may ask to install Apple's free Command Line Tools — click **Install**, then run `./install.sh` again. Prism builds on your Mac in about 30 seconds and opens on your desktop.

Prefer a ready-made app? Download `Prism.zip` from the [Releases](../../releases) page, unzip it and move **Prism** to Applications. Because Prism isn't notarised by Apple, macOS blocks it the first time. Try to open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Set up (1 minute)

1. Click **"Add your free Gemini key to start"** under the input bar.
2. Click **Get a free key**, sign in with Google and click **Create API key**.
3. Paste the key into Prism and click **Save**.

That's it. Type an idea, pick a mode, press **⌘↩**.

## Tips

- **⌃⌥P** shows or hides Prism from any app.
- **⌘D** starts voice typing; **Esc** stops it, and **⌘↩** stops it and writes the prompt. It switches off after a minute without words.
- After an update, macOS may ask for your password once so the new version can open your saved Gemini key.
- **✕ Clear** wipes the idea and the prompt; **Copy** copies it again.
- The ✨ wand in the menu bar has: Keep on top, Open at login, Match wallpaper colour, Change or remove your Gemini key, Quit.
- On Gemini's free tier, Google may use what you send to improve its products — don't paste passwords or confidential data.

## Add your own modes

Modes live in the `modes` list at the top of `Prism.swift`. Each one has a name, an SF Symbol, a question, a placeholder and a short hint telling Gemini what to focus on. You can also attach a full skill text with `skill:` and `skillName:` — Prism will tailor the prompt to it and append the skill word for word. Re-run `./install.sh` after editing.

## Contributing

Ideas, bug reports and new modes are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) to get started.

## License

MIT
