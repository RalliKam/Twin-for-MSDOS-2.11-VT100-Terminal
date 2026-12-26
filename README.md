# TWIN DOS V 2.1

A two-panel file manager for the V20-MBC running DOS 2.11 with a VT100
terminal. The interface uses an 80-column, 24-row display and DOS 8.3
file names.

<img width="1077" height="777" alt="grafik" src="https://github.com/user-attachments/assets/18f9d22b-f01b-4f89-9f93-b9e77f582ed7" />

## Turbo Pascal 3.0

Turbo Pascal 3.0, DOS 2.11 /  Ready for V20-MBC with VT100 Terminal

## Features

- Two independent directory panels with drive and path navigation
- Alphabetical sorting, with directories listed before files
- File names, dates (DD-MM-YY), and sizes in KB
- Copy, delete, rename, and text-file viewing
- Buffered screen updates and line-by-line text display
- Up to 240 entries per panel

## Files

| File | Description |
| --- | --- |
| `TWIN.COM` | Ready-to-run DOS executable |
| `TWIN.PAS` | Turbo Pascal source code |
| `LICENSE` | GNU General Public License, version 3 |

## Running

Copy `TWIN.COM` to a DOS drive and run

```dos
TWIN
```

The program starts with both panels at the root of drive A:.
Configure the terminal for VT100/ANSI sequences and an 80 x 24 display.
Arrow keys should send ESC [ or ESC O sequences.

## Controls

| Key | Action |
| --- | --- |
| Up / Down | Select an entry |
| Left / Right | Switch panels |
| Enter | Open the selected directory |
| Backspace | Go to the parent directory |
| L | Log a drive or directory path |
| C | Copy the selected file to the other panel |
| D | Delete the selected file after confirmation |
| R | Rename the selected file |
| S | Show a text file |
| H | Open help |
| Q | Quit |

Copying over an existing file prompts for confirmation. In the text
viewer, press any key for the next page or Q to quit.

## Building from source

Open `TWIN.PAS` in Turbo Pascal 3.01A for DOS. Set the compiler output
to **Com-file** in the compiler options and compile. The resulting
`TWIN.COM` can be used directly on the target system.

## License

Copyright (c) 2026 Ralf Kammel.

This project is licensed under the GNU General Public License, version
3 or (at your option) any later version. See [LICENSE](LICENSE).
