# Contributing to Prism

Thanks for helping out. Small, focused changes are very welcome.

## Build it

```bash
git clone https://github.com/OmDesai1221/prism.git
cd prism
./install.sh
```

This builds Prism on your Mac, puts it in Applications and opens it. Run `./install.sh` again after each change.

## Add a mode

Modes live in the `modes` list at the top of `Prism.swift`. Add one `Mode(...)` entry with:

- `name`: the short label on the button
- `symbol`: an [SF Symbol](https://developer.apple.com/sf-symbols/) name
- `question`: the headline shown when the mode is picked
- `placeholder`: an example of what to type
- `hint`: what the prompt should focus on

## Before you open a pull request

- Keep the app in one file, `Prism.swift`.
- Test your change on your own Mac.
- Say what you changed and how you tested it.

## Be kind

Be patient and respectful. Everyone here is giving their free time.
