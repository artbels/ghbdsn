# ghbdsn

`ghbdsn` is what you get when you type «привіт» ("hi" in Ukrainian) with the English layout on. LayoutFixer fixes that for you as you type. English ↔ Ukrainian, Windows, open source.

```
ghbdsn zr cghfdb   →   привіт як справи
руддщ цщкдв        →   hello world
```

You type without looking at the language indicator. A few letters in, LayoutFixer notices that the current layout produces gibberish while the other one produces a real word. It erases what you typed, retypes it correctly and switches the layout.

**[Try it in the browser](https://artbels.github.io/ghbdsn/)** without installing anything (the page is in Ukrainian). [Українська версія](README.md)

## Why another switcher

Punto Switcher did this well for years, but it is closed source, owned by Yandex and built for Russian. A program that sees every keystroke should be readable. LayoutFixer is a single AutoHotkey script of about 1,400 lines with no network calls at all.

## Install

Paste into PowerShell:

```powershell
irm https://raw.githubusercontent.com/artbels/ghbdsn/main/install.ps1 | iex
```

It installs [AutoHotkey v2](https://www.autohotkey.com/) through winget if needed, puts LayoutFixer into `%LOCALAPPDATA%\LayoutFixer`, adds it to startup and launches it. Run the same command to update; your settings are kept. Read [install.ps1](install.ps1) first, it is short.

Or clone the repository, install AutoHotkey v2 and run `install.cmd`, or just start `LayoutFixer.ahk` from any folder.

To remove it, run `%LOCALAPPDATA%\LayoutFixer\uninstall.cmd`.

Requires Windows 10 or 11 with an English and a Ukrainian layout. The tray menu and comments are in Ukrainian.

## Use

Just type. If it fixed something it should not have, press **Pause** or double-tap **Shift**: the fix is undone and the word is remembered as an exception. The same keys convert the last word or the selected text manually. **Ctrl+Alt+K** toggles auto-fixing.

## Features

- Fixes a word while you are still typing it, usually at the fourth letter. Short words (even one-letter ones) are fixed as soon as you press space.
- Handles short words of one to three letters and first names in both languages.
- Leaves alone words with digits, URLs, camelCase, ALL-CAPS abbreviations and about 200 tech words (api, json, git).
- Stays out of password fields, password managers, terminals, code editors and remote-desktop windows. The app list is in `settings.ini`.
- Verifies that the corrected text actually appeared in the field.
- Text snippets: type `;thx` and get your saved text, in either layout (`snippets.ini`).
- Learns from your undos (`exceptions.txt`, plain text).

## How it decides

Every word is read twice, as English and as Ukrainian. Three signals are combined:

1. Dictionaries of 57k English and 64k Ukrainian words from frequency lists.
2. Character trigram scores, so words missing from the dictionary still work and an ordinary typo is not mistaken for a wrong layout.
3. Frequency tables for one-to-three-letter words, with stricter thresholds right after a word that clearly belongs to the current layout.

All thresholds live in `model/params.tsv`. The model can be rebuilt with the scripts in `tools`.

## Numbers

Measured on subtitle frequency lists; every tenth word was held out from training.

| Metric | Ukrainian | English |
|---|---|---|
| Known word typed in the wrong layout: fixed | 99.9% | 99.9% |
| Word not in the dictionary: fixed | 92.7% | 89.8% |
| Word typed in its own layout: wrongly changed | 0.02% | 0.05% |
| Average letter at which the fix happens | 4 | 4 |

The detector exists twice: a JavaScript reference (`tools/lib.js`) and the AutoHotkey code. `tools/parity.js` runs 60,000 cases through both and requires zero differences. Sixty more scenarios simulate typing whole phrases.

## Limitations

- Windows only. macOS has no AutoHotkey; a port (for example on Hammerspoon) can reuse the model and the reference detector.
- English + Ukrainian only. No Russian, on principle. A third layout is ignored.
- A standalone English letter `s d e f g p z q` followed by a space becomes a Ukrainian one-letter word. Pause undoes it and remembers.
- Single-key shortcuts on web pages look like typing to the script.
- Does not work in windows running as administrator unless the script is elevated too.

## Privacy

Keystrokes are kept in memory only, for the last few words. The script writes to disk only the exception words you chose by undoing a fix, and a diagnostic file without any text when you ask for it from the tray menu. There is no network code.

## Make it yours

Treat LayoutFixer as a base you can adapt. Everything it relies on is plain text: dictionaries, names, tech words, exceptions, thresholds. You do not have to be a programmer: open the repository folder in [Claude Code](https://claude.com/claude-code) or another AI assistant and say what you need, for example "add my project names so it leaves them alone" or "it breaks the word X, find out why and fix it". `tools/evaluate.js` shows whether quality dropped and `tools/parity.js` whether the script still matches the reference. Pull requests are welcome.

## License

Code: [MIT](LICENSE). The data in `model` is derived from [FrequencyWords](https://github.com/hermitdave/FrequencyWords) (OpenSubtitles 2018) and is licensed under [CC BY-SA 4.0](model/LICENSE.md).

Author: Artem Bilodid, [artbels.com](https://artbels.com).
