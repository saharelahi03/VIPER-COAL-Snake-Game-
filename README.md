# 🐍 VIPER — 8086 Assembly Snake Game

> A classic Snake game written entirely in **8086 Assembly Language** for DOS / DOSBox.
> **Computer Organization and Assembly Language (COAL) — Semester Project**

| Team Member | Roll No. |
|-------------|----------|
| Member 1    | 25L0004  |
| Member 2    | 25L0022  |

---

## 📖 About

**VIPER** is a Snake game where you steer a constantly moving viper around the arena, eat diamonds 💎 to grow, rack up points and avoid crashing into walls, obstacles or your own tail.

It features three difficulty modes, a live HUD with score and timer, a time-limited bonus item, pause/resume, a result screen and **persistent high scores** saved per mode. Under the hood it uses custom **keyboard (INT 9)** and **timer (INT 8)** interrupt handlers and writes directly to **video memory at `B800h`**.

---

## ✨ Features

- 🎮 **Smooth movement** — Arrow keys or **W / A / S / D**; the snake can't instantly reverse into itself
- 💎 **Food & growth** — Diamonds spawn on random empty cells; each one grows the snake by one cell
- ☀️ **Bonus item** — After every 5 diamonds a sun appears for 5 seconds for extra points (no growth)
- ⚡ **Increasing speed** — Every 2nd diamond makes the snake faster, down to the mode's minimum delay
- 🧱 **Three difficulty levels** with different arena layouts and obstacles
- 💥 **Collision detection** — Border, obstacles and self; the result screen shows what you hit
- ⏸️ **Pause / resume** and quick return to the title screen
- 🏆 **High scores** — Best score kept separately for each mode and saved to `VIPER.DAT`
- 📊 **HUD** — Score, best score, snake size, speed level, mode and elapsed time (`mm:ss`)

---

## 🎚️ Difficulty Levels

| Mode       | Arena                                                         | Starting Speed          | Points (💎 / ☀️) |
|------------|---------------------------------------------------------------|-------------------------|-----------------|
| **Easy**   | Empty arena, no internal obstacles                            | 13 timer ticks per move | 5 / 25          |
| **Medium** | Four horizontal bars                                          | 9 timer ticks per move  | 10 / 50         |
| **Hard**   | Horizontal bars, vertical pillars + 16 random rocks           | 6 timer ticks per move  | 15 / 75         |

All modes have a border around the arena. In Hard mode the random rocks avoid the snake's starting lane.

---

## 🎮 Controls

| Key                    | Action                                  |
|------------------------|-----------------------------------------|
| `↑ ↓ ← →` / `W A S D`  | Change direction                        |
| `↑ ↓` / `W S` / `1–3`  | Select mode on the title screen         |
| `ENTER`                | Start game / play again                 |
| `P`                    | Pause / resume                          |
| `ESC`                  | Return to title screen                  |
| `ESC` / `M`            | Back to menu from the result screen     |

---

## 🚀 How to Build & Run

### Requirements
- [DOSBox](https://www.dosbox.com/)
- [NASM](https://www.nasm.us/) (Netwide Assembler)

### Steps
1. Clone the repository:
   ```bash
   git clone https://github.com/saharelahi03/VIPER-COAL-Snake-Game-.git
   ```
2. Open DOSBox and mount the project folder (example):
   ```
   mount c c:\path\to\VIPER-COAL-Snake-Game-
   c:
   ```
3. Assemble to a `.COM` file and run:
   ```
   nasm viper.asm -o viper.com
   viper
   ```

`VIPER.DAT` is created automatically the first time you set a new record.

---

## 🧠 COAL Concepts Used

| Concept | How it's used in VIPER |
|---------|------------------------|
| **Registers & segmentation** | `AX, BX, CX, DX, SI, DI, BP` for data/indexing; `ES = B800h` for video memory; segment `0000h` for the interrupt vector table |
| **Stack & procedures** | `CALL/RET`, `PUSH/POP`, stack parameters via `[BP+4]`, `[BP+6]` and `RET n` |
| **Arithmetic** | `ADD, SUB, INC, DEC, MUL, DIV` for screen offsets, scores, timers, random positions |
| **Logic & bit operations** | `AND, OR, XOR, TEST`, shifts for scan-code masking, ring-buffer wrap, toggles |
| **Branching** | `CMP` + conditional jumps for menus, collisions, mode selection and state changes |
| **Indexed / indirect addressing** | Lookup tables (`stateTbl`, `keyMap`, `moveMap`, `lvStart`, `lvFloor`, obstacle maps); indirect state calls |
| **String instructions** | `REP STOSW` to fill the screen, `LODSB` / `STOSW` for text and tables |
| **Hardware interrupts** | Custom **IRQ0 (INT 8)** timer and **IRQ1 (INT 9)** keyboard handlers |
| **BIOS / DOS interrupts** | `INT 10h` video mode, `INT 1Ah` random seed, `INT 21h` file I/O and exit |
| **Port I/O & PIT** | `IN/OUT` to keyboard, PIC and PIT; PIT reprogrammed to ~73 ticks/sec, chaining to the BIOS handler |
| **Direct video memory** | Character + attribute bytes written straight to `B800h` |
| **Circular buffers** | 16-byte keyboard ring buffer; `trail[]` circular array for the snake body (no shifting) |
| **Pseudo-random numbers** | Linear congruential generator (`Rnd`) mapped into a range with `DIV` |
| **File handling** | DOS `INT 21h` open / read / create / write / close for `VIPER.DAT` |

---

## 🏗️ Program Structure

```
start ──► HookVectors ──► StateLoop ──┬──► TitleScreen  (mode selection)
                                      ├──► RunRound     (gameplay loop)
                                      └──► EndScreen    (results & records)
                         UnhookVectors ◄── on quit (restores INT 8 / INT 9 + timer rate)
```

**Key subroutines**

- **Flow:** `start`, `StateLoop`, `TitleScreen`, `RunRound`, `EndScreen`, `NewRound`
- **Keyboard:** `Kbd_ISR`, `PollKey`, `ReadKey`, `ClearKeys`, `KeyToDir`, `PushTurn`, `TakeTurn`
- **Video:** `CellAddr`, `FillScreen`, `SetCell`, `RowLine`, `ColLine`, `PutText`, `PutLogo`, `PutTextMid`, `PutNumber`, `PutClock`, `DrawFrame`
- **Gameplay:** `BuildBorder`, `BuildLevel`, `StepViper`, `FreeCell`, `SpawnFood`, `SpawnBonus`, `RefreshHud`, `DrawHud`
- **Timer jobs:** `Tick_ISR`, `JobClock`, `JobBonus`, `JobFx`, `WaitTicks`, `Rnd`
- **Records:** `ReadBestFile`, `WriteBestFile`, `RecordBest`
- **Interrupts:** `HookVectors`, `UnhookVectors`

---

## 🔄 Execution Flow

1. Switch to 80×25 text mode and seed the random generator
2. Load high scores from `VIPER.DAT` and install custom timer/keyboard handlers
3. Title screen → player picks Easy, Medium or Hard
4. New round: draw border, obstacles, HUD, snake and first diamond
5. Main loop reads keys and moves the snake on each timer interval
6. Diamonds grow the snake and speed it up; a sun bonus appears every 5 diamonds
7. On collision the result screen shows the reason and stats; new records are saved
8. Play again, go back to the menu, or quit (original interrupts are restored)

---

## 👥 Work Division

| Member | Responsibilities |
|--------|------------------|
| **25L0022** | Program entry & state flow, title/mode screen, video & drawing routines, arena border & obstacle layouts, HUD & result screen, high-score saving (`RecordBest`, `ReadBestFile`, `WriteBestFile`) |
| **25L0004** | Keyboard interrupt & input queue, direction mapping & turn queue, timer interrupt & background jobs, core gameplay (`NewRound`, `StepViper`), random placement & collectibles, pause/resume, interrupt hook/unhook |

---

## 📁 Repository Contents

```
├── viper.asm                                       # Game source code
├── COAL_project_snakegame25l0004_25l0022.pdf       # Project report (PDF)
├── COAL_project_snakegame25l0004_25l0022.docx      # Project report (Word)
└── README.md
```

---

## 📜 License

Made for academic purposes as part of the COAL course semester project.
