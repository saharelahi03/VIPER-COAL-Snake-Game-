; #############################################################################
;
;    V I P E R   -   a snake game for the 8086
;    Computer Organization & Assembly Language  -  Semester Project
;
; #############################################################################
;
;  How to build :  nasm viper.asm -o viper.com      (NASM, flat binary)
;  How to run   :  viper                            (inside DOSBox)
;
;  Gameplay
;    * Steer the viper with the arrow keys (or W A S D); it never stops.
;    * Diamonds make it longer and give points; it speeds up as it grows.
;    * A white SUN bonus pops up every 5 diamonds and vanishes after
;      5 seconds - grab it for a big bonus.
;    * Hitting the border, a block or your own tail ends the round.
;    * Three modes: EASY (empty arena), MEDIUM (4 bars), HARD (bars,
;      pillars and scattered rocks). Best score of every mode is kept
;      in VIPER.DAT.
;    * P pauses, ESC returns to the title screen.
;
;  Where the project requirements are met
;    [1] Subroutines ............ every job lives in its own routine
;    [2] Stack parameters ....... routines tagged "STACK-PARAM" read their
;                                 arguments through BP and clean up with RET n
;    [3] Keyboard handling ...... own IRQ1 / INT 9 handler -> 16-byte ring
;    [4] Video memory ........... text screen written directly at B800h
;    [5] Hardware interrupts .... IRQ0 / INT 8 (PIT sped up to ~73 Hz)
;                                 and IRQ1 / INT 9
;    [6] Multitasking ........... activities that run on their own:
;                                   - main loop     : moves the viper
;                                   - timer job 1   : round clock (mm:ss)
;                                   - timer job 2   : bonus countdown
;                                   - timer job 3   : logo colours / blinking
;    [7] Program states ......... TITLE -> ROUND (+ pause) -> RESULT -> ...
; #############################################################################

[org 0x0100]
        jmp     start

; ------------------------------- equates -------------------------------------
SCREEN      equ 0xB800
MAXLEN      equ 1800            ; more than the 1716 free arena cells

; program states
S_TITLE     equ 0
S_ROUND     equ 1
S_RESULT    equ 2
S_QUIT      equ 3

; scan codes
K_ESC       equ 0x01
K_1         equ 0x02
K_3         equ 0x04
K_W         equ 0x11
K_P         equ 0x19
K_ENTER     equ 0x1C
K_A         equ 0x1E
K_S         equ 0x1F
K_D         equ 0x20
K_M         equ 0x32
K_UP        equ 0x48
K_LEFT      equ 0x4B
K_RIGHT     equ 0x4D
K_DOWN      equ 0x50

; movement = change of video offset
GO_UP       equ -160
GO_DOWN     equ 160
GO_LEFT     equ -2
GO_RIGHT    equ 2

; colours / characters   (cell word = attribute*256 + character)
C_EMPTY     equ 0x1720          ; blue floor
C_BORDER    equ 0x3BB0          ; cyan textured border
CH_BORDER   equ 0xB0
C_BLOCK     equ 0x16DB          ; orange solid block
CH_BLOCK    equ 0xDB
C_SKIN      equ 0x1A6F          ; body  'o'  light green on blue
C_HEAD      equ 0x1E01          ; head  smiley, yellow on blue
CH_FOOD     equ 0x04            ; diamond
C_FOOD      equ 0x1C04
CH_BONUS    equ 0x0F            ; sun
C_BONUS     equ 0x1F0F
FX_XOR      equ 0x01            ; blink: flips colour bit 0
C_CRASH     equ 0x4E2A          ; yellow '*' on red

A_HUD       equ 0x70            ; HUD: black on grey
A_HUDNUM    equ 0x71            ; HUD numbers: blue on grey
A_PAGE      equ 0x1F            ; title page: white on blue

HUD_ROW     equ 24              ; status line is at the bottom
ARENA_TOP   equ 1               ; free rows 1..22
ARENA_ROWS  equ 22
ARENA_LEFT  equ 1               ; free cols 1..78
ARENA_COLS  equ 78
START_ROW   equ 11

LOGO_ROW    equ 2
LOGO_COL    equ 24
LOGO_W      equ 31
LOGO_CH     equ 0xDB

HZ          equ 73              ; timer interrupts per second
BONUS_TIME  equ 5*HZ            ; bonus stays 5 seconds
BONUS_EVERY equ 5               ; bonus after every 5 diamonds

; --------------------------------- data --------------------------------------
appState    db S_TITLE
frozen      db 0
clockOn     db 0
gotBest     db 0
hitChar     db 0
bonusOn     db 0

level       dw 0                ; 0 easy, 1 medium, 2 hard
pick        dw 0
curScore    dw 0
vLen        dw 0
vHead       dw 0                ; head slot inside trail[] (circular)
heading     dw GO_RIGHT
turnQ       dw 0, 0
turnCount   dw 0
stepWait    dw 0
eatCount    dw 0
foodAt      dw 0
bonusAt     dw 0
bonusLeft   dw 0
lastStep    dw 0
hitAt       dw 0

; written by the timer handler
tickCount   dw 0
secCount    dw 0
secFrac     db 0
fxCount     db 0
biosCount   db 0
logoIdx     dw 0

kbRing      times 16 db 0
kbOut       db 0
kbIn        db 0

prevTimer   dd 0
prevKbd     dd 0
rngState    dw 0

bestTbl     dw 0, 0, 0
bestName    db 'VIPER.DAT', 0

logoTint    db 0x1E, 0x1B, 0x1D, 0x1A, 0x1C, 0x1F   ; colour cycle of the logo

; mode tables
lvStart     dw 13, 9, 6         ; ticks per step at start
lvFloor     dw 5, 3, 2          ; fastest
lvValue     dw 5, 10, 15        ; points per diamond
lvBonus     dw 25, 50, 75       ; points per sun
lvName      dw tEasy, tMed, tHard
lvInfo      dw iEasy, iMed, iHard

tEasy       db 'EASY', 0
tMed        db 'MEDIUM', 0
tHard       db 'HARD', 0
iEasy       db 'empty arena  -  relaxed speed', 0
iMed        db 'four bars  -  quicker viper', 0
iHard       db 'bars, pillars, rocks  -  very fast', 0

logo1       db '#   #  ###  ####   #####  #### ', 0
logo2       db '#   #   #   #   #  #      #   #', 0
logo3       db '#   #   #   ####   ####   #### ', 0
logo4       db ' # #    #   #      #      #  # ', 0
logo5       db '  #    ###  #      #####  #   #', 0
tChoose     db '[ CHOOSE A MODE ]', 0
tBest       db 'record', 0
tKeys1      db 'ARROWS / WASD  steer      P  pause      ESC  title screen', 0
tKeys2      db 'diamond = grow     sun = bonus (5 s)     avoid every block!', 0
tHelp       db 'up/down + ENTER   or press 1  2  3          ESC  leave game', 0
tFooter     db '- 8086 assembly project -', 0

hTitle      db ' VIPER ', 0
hMode       db 'Mode:', 0
hPts        db 'Pts:', 0
hBest       db 'Best:', 0
hSize       db 'Size:', 0
hLv         db 'Lv:', 0
hTime       db 'T:', 0
hPause      db 'PAUSE', 0
hClear      db '     ', 0

eTitle      db '~  ROUND OVER  ~', 0
eWall       db 'You slammed into the border.', 0
eBlock      db 'You ran into a block.', 0
eSelf       db 'You bit your own tail.', 0
ePts        db 'points', 0
eSize       db 'size', 0
eTime       db 'time', 0
eBest       db 'record', 0
eRecord     db '>>> NEW RECORD <<<', 0
eHelp       db 'ENTER  again        ESC  title', 0
tBye        db 'VIPER closed. Bye!', 13, 10, '$'

; =============================================================================
;                               ENTRY POINT
; =============================================================================
start:
        cld
        mov     ax, 0x0003              ; text mode 80 x 25, 16 colours
        int     0x10
        mov     ah, 0x01                ; cursor off
        mov     cx, 0x2000
        int     0x10
        xor     ah, ah                  ; random seed = BIOS tick count
        int     0x1A
        mov     [rngState], dx
        call    ReadBestFile
        call    HookVectors

; The program is a small state machine: each state is one routine.
; The routine sets [appState] to the next state before it returns.
StateLoop:
        mov     bl, [appState]
        cmp     bl, S_QUIT
        jae     Shutdown
        xor     bh, bh
        shl     bx, 1
        call    [stateTbl+bx]           ; indirect call through the table
        jmp     StateLoop

stateTbl    dw TitleScreen, RunRound, EndScreen

Shutdown:
        call    UnhookVectors
        mov     ax, 0x0003
        int     0x10
        mov     dx, tBye
        mov     ah, 0x09
        int     0x21
        mov     ax, 0x4C00
        int     0x21

; =============================================================================
;                    HOOKING / UNHOOKING THE INTERRUPTS
; =============================================================================
HookVectors:
        push    ax
        push    es
        xor     ax, ax
        mov     es, ax                  ; ES -> interrupt vector table
        cli
        mov     ax, [es:8*4]
        mov     [prevTimer], ax
        mov     ax, [es:8*4+2]
        mov     [prevTimer+2], ax
        mov     ax, [es:9*4]
        mov     [prevKbd], ax
        mov     ax, [es:9*4+2]
        mov     [prevKbd+2], ax
        mov     word [es:8*4], Tick_ISR
        mov     [es:8*4+2], cs
        mov     word [es:9*4], Kbd_ISR
        mov     [es:9*4+2], cs
        mov     al, 0x36                ; PIT ch.0, mode 3, divisor 4000h
        out     0x43, al                ; 1193182 / 16384 = 72.8 Hz
        mov     ax, 0x4000
        out     0x40, al
        mov     al, ah
        out     0x40, al
        sti
        pop     es
        pop     ax
        ret

UnhookVectors:
        push    ax
        push    es
        xor     ax, ax
        mov     es, ax
        cli
        mov     ax, [prevTimer]
        mov     [es:8*4], ax
        mov     ax, [prevTimer+2]
        mov     [es:8*4+2], ax
        mov     ax, [prevKbd]
        mov     [es:9*4], ax
        mov     ax, [prevKbd+2]
        mov     [es:9*4+2], ax
        mov     al, 0x36                ; PIT back to the standard 18.2 Hz
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        sti
        pop     es
        pop     ax
        ret

; =============================================================================
;  IRQ0 / INT 8  -  timer handler, ~73 times a second
;  Besides counting ticks for the main loop it runs three background jobs
;  that progress on their own, whatever the main loop is doing.
; =============================================================================
Tick_ISR:
        push    ax
        push    bx
        push    cx
        push    di
        push    ds
        push    es
        push    cs
        pop     ds
        inc     word [tickCount]
        call    JobClock
        call    JobBonus
        call    JobFx

        inc     byte [biosCount]        ; let BIOS run on 1 tick out of 4
        test    byte [biosCount], 3     ; so the DOS clock stays correct
        jnz     .ownEoi
        pop     es
        pop     ds
        pop     di
        pop     cx
        pop     bx
        pop     ax
        jmp     far [cs:prevTimer]      ; BIOS sends EOI and does IRET
.ownEoi:
        mov     al, 0x20
        out     0x20, al
        pop     es
        pop     ds
        pop     di
        pop     cx
        pop     bx
        pop     ax
        iret

; job 1 : round clock shown on the HUD
JobClock:
        cmp     byte [clockOn], 1
        jne     .ret
        inc     byte [secFrac]
        cmp     byte [secFrac], HZ
        jb      .ret
        mov     byte [secFrac], 0
        inc     word [secCount]
        mov     ax, HUD_ROW
        push    ax
        mov     ax, 65
        push    ax
        mov     ax, A_HUDNUM
        push    ax
        push    word [secCount]
        call    PutClock
.ret:   ret

; job 2 : bonus countdown - removes the sun when its time is up
JobBonus:
        cmp     byte [clockOn], 1
        jne     .ret
        cmp     byte [bonusOn], 1
        jne     .ret
        dec     word [bonusLeft]
        jnz     .ret
        mov     byte [bonusOn], 0
        mov     ax, SCREEN
        mov     es, ax
        mov     di, [bonusAt]
        cmp     byte [es:di], CH_BONUS
        jne     .ret
        mov     word [es:di], C_EMPTY
.ret:   ret

; job 3 : effects every 1/4 s - logo colours on the title, blinking items
JobFx:
        inc     byte [fxCount]
        cmp     byte [fxCount], 18
        jb      .ret
        mov     byte [fxCount], 0
        mov     ax, SCREEN
        mov     es, ax
        cmp     byte [appState], S_TITLE
        je      .logo
        cmp     byte [appState], S_ROUND
        jne     .ret
        mov     di, [foodAt]
        cmp     byte [es:di], CH_FOOD
        jne     .sun
        xor     byte [es:di+1], FX_XOR
.sun:   cmp     byte [bonusOn], 1
        jne     .ret
        mov     di, [bonusAt]
        cmp     byte [es:di], CH_BONUS
        jne     .ret
        xor     byte [es:di+1], FX_XOR
.ret:   ret
.logo:  mov     bx, [logoIdx]
        inc     bx
        cmp     bx, 6
        jb      .idxOk
        xor     bx, bx
.idxOk: mov     [logoIdx], bx
        mov     al, [logoTint+bx]
        mov     di, (LOGO_ROW*80+LOGO_COL)*2
        mov     bx, 5
.row:   push    di
        mov     cx, LOGO_W
.col:   cmp     byte [es:di], LOGO_CH
        jne     .next
        mov     [es:di+1], al
.next:  add     di, 2
        loop    .col
        pop     di
        add     di, 160
        dec     bx
        jnz     .row
        ret

; =============================================================================
;  IRQ1 / INT 9  -  keyboard handler
;  Takes the scan code from port 60h; key presses go into kbRing.
; =============================================================================
Kbd_ISR:
        push    ax
        push    bx
        push    ds
        push    cs
        pop     ds
        in      al, 0x60
        cmp     al, 0xE0                ; prefix byte of extended keys
        je      .eoi
        test    al, 0x80                ; releases are not needed
        jnz     .eoi
        mov     bl, [kbIn]
        xor     bh, bh
        mov     [kbRing+bx], al
        inc     bl
        and     bl, 0x0F
        cmp     bl, [kbOut]             ; ring full -> forget the key
        je      .eoi
        mov     [kbIn], bl
.eoi:   mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     bx
        pop     ax
        iret

; =============================================================================
;                          KEYBOARD HELPERS
; =============================================================================
; PollKey : AL = next scan code from buffer, or 0 if empty (non-blocking)
PollKey:
        push    bx
        cli
        mov     bl, [kbOut]
        cmp     bl, [kbIn]
        jne     .have
        sti
        xor     al, al
        pop     bx
        ret
.have:  xor     bh, bh
        mov     al, [kbRing+bx]
        inc     bl
        and     bl, 15
        mov     [kbOut], bl
        sti
        pop     bx
        ret

; ReadKey : AL = scan code (waits, CPU halts between interrupts)
ReadKey:
        call    PollKey
        or      al, al
        jnz     .got
        hlt
        jmp     ReadKey
.got:   ret

ClearKeys:
        push    ax
        cli
        mov     al, [kbIn]
        mov     [kbOut], al
        sti
        pop     ax
        ret

; KeyToDir(scancode) -> AX = movement for that key, 0 if not a steering key
; Looks the key up in a small table instead of a chain of compares. STACK-PARAM
keyMap      db K_UP, K_W, K_DOWN, K_S, K_LEFT, K_A, K_RIGHT, K_D
moveMap     dw GO_UP, GO_UP, GO_DOWN, GO_DOWN, GO_LEFT, GO_LEFT, GO_RIGHT, GO_RIGHT

KeyToDir:
        push    bp
        mov     bp, sp
        push    bx
        push    cx
        mov     al, [bp+4]
        xor     bx, bx
        mov     cx, 8
.scan:  cmp     al, [keyMap+bx]
        je      .hit
        inc     bx
        loop    .scan
        xor     ax, ax
        jmp     .out
.hit:   shl     bx, 1
        mov     ax, [moveMap+bx]
.out:   pop     cx
        pop     bx
        pop     bp
        ret     2

; PushTurn(direction) : remember up to 2 pending turns           STACK-PARAM
PushTurn:
        push    bp
        mov     bp, sp
        push    ax
        push    bx
        mov     bx, [turnCount]
        cmp     bx, 2
        jae     .full
        shl     bx, 1
        mov     ax, [bp+4]
        mov     [turnQ+bx], ax
        inc     word [turnCount]
.full:  pop     bx
        pop     ax
        pop     bp
        ret     2

; TakeTurn : take the next valid turn (no reversing into yourself)
TakeTurn:
        push    ax
        push    bx
.try:   cmp     word [turnCount], 0
        je      .done
        mov     ax, [turnQ]
        mov     bx, [turnQ+2]
        mov     [turnQ], bx
        dec     word [turnCount]
        mov     bx, ax
        add     bx, [heading]               ; opposite direction sums to 0
        jz      .try
        cmp     ax, [heading]               ; same direction: nothing to do
        je      .try
        mov     [heading], ax
.done:  pop     bx
        pop     ax
        ret

; =============================================================================
;                         VIDEO SUBROUTINES
;  (all parameters are passed on the stack and removed with RET n)
; =============================================================================

; CellAddr(row, col) -> AX = (row*80 + col)*2                 STACK-PARAM
CellAddr:
        push    bp
        mov     bp, sp
        push    dx
        mov     ax, [bp+6]              ; row
        mov     dx, 80
        mul     dx
        add     ax, [bp+4]              ; col
        shl     ax, 1
        pop     dx
        pop     bp
        ret     4

; FillScreen(charattr)                                          STACK-PARAM
FillScreen:
        push    bp
        mov     bp, sp
        push    ax
        push    cx
        push    di
        push    es
        mov     ax, SCREEN
        mov     es, ax
        xor     di, di
        mov     ax, [bp+4]
        mov     cx, 2000
        rep     stosw
        pop     es
        pop     di
        pop     cx
        pop     ax
        pop     bp
        ret     2

; SetCell(row, col, charattr)                                    STACK-PARAM
SetCell:
        push    bp
        mov     bp, sp
        push    ax
        push    di
        push    es
        push    word [bp+8]
        push    word [bp+6]
        call    CellAddr
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     ax, [bp+4]
        mov     [es:di], ax
        pop     es
        pop     di
        pop     ax
        pop     bp
        ret     6

; RowLine(row, col, length, charattr)                          STACK-PARAM
RowLine:
        push    bp
        mov     bp, sp
        push    ax
        push    cx
        push    di
        push    es
        push    word [bp+10]
        push    word [bp+8]
        call    CellAddr
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     cx, [bp+6]
        mov     ax, [bp+4]
        rep     stosw
        pop     es
        pop     di
        pop     cx
        pop     ax
        pop     bp
        ret     8

; ColLine(row, col, length, charattr)                          STACK-PARAM
ColLine:
        push    bp
        mov     bp, sp
        push    ax
        push    cx
        push    di
        push    es
        push    word [bp+10]
        push    word [bp+8]
        call    CellAddr
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     cx, [bp+6]
        jcxz    .done
        mov     ax, [bp+4]
.next:  mov     [es:di], ax
        add     di, 160
        loop    .next
.done:  pop     es
        pop     di
        pop     cx
        pop     ax
        pop     bp
        ret     8

; PutText(row, col, attr, stringPtr)   zero-terminated          STACK-PARAM
PutText:
        push    bp
        mov     bp, sp
        push    ax
        push    si
        push    di
        push    es
        push    word [bp+10]
        push    word [bp+8]
        call    CellAddr
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     si, [bp+4]
        mov     ah, [bp+6]
.next:  lodsb
        or      al, al
        jz      .done
        stosw
        jmp     .next
.done:  pop     es
        pop     di
        pop     si
        pop     ax
        pop     bp
        ret     8

; PutLogo(row, col, attr, stringPtr)  '#' is drawn as a solid block
PutLogo:                                                   ; STACK-PARAM
        push    bp
        mov     bp, sp
        push    ax
        push    si
        push    di
        push    es
        push    word [bp+10]
        push    word [bp+8]
        call    CellAddr
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     si, [bp+4]
        mov     ah, [bp+6]
.next:  lodsb
        or      al, al
        jz      .done
        cmp     al, '#'
        jne     .put
        mov     al, LOGO_CH
.put:   stosw
        jmp     .next
.done:  pop     es
        pop     di
        pop     si
        pop     ax
        pop     bp
        ret     8

; TextLen(stringPtr) -> AX                                        STACK-PARAM
TextLen:
        push    bp
        mov     bp, sp
        push    si
        mov     si, [bp+4]
        xor     ax, ax
.next:  cmp     byte [si], 0
        je      .done
        inc     si
        inc     ax
        jmp     .next
.done:  pop     si
        pop     bp
        ret     2

; PutTextMid(row, attr, stringPtr)                            STACK-PARAM
PutTextMid:
        push    bp
        mov     bp, sp
        push    ax
        push    dx
        push    word [bp+4]
        call    TextLen
        mov     dx, 80
        sub     dx, ax
        shr     dx, 1                   ; col = (80 - len) / 2
        push    word [bp+8]
        push    dx
        push    word [bp+6]
        push    word [bp+4]
        call    PutText
        pop     dx
        pop     ax
        pop     bp
        ret     6

; PutNumber(row, col, attr, value, width)  zero-padded decimal    STACK-PARAM
PutNumber:
        push    bp
        mov     bp, sp
        push    ax
        push    bx
        push    cx
        push    dx
        push    di
        push    es
        push    word [bp+12]
        push    word [bp+10]
        call    CellAddr
        mov     di, ax
        mov     cx, [bp+4]              ; width
        mov     bx, cx
        dec     bx
        shl     bx, 1
        add     di, bx                  ; start at the last digit
        mov     ax, SCREEN
        mov     es, ax
        mov     ax, [bp+6]
        mov     bx, 10
.next:  xor     dx, dx
        div     bx
        add     dl, '0'
        mov     dh, [bp+8]
        mov     [es:di], dx
        sub     di, 2
        loop    .next
        pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        pop     bp
        ret     10

; PutClock(row, col, attr, secCount)  shows mm:ss                STACK-PARAM
PutClock:
        push    bp
        mov     bp, sp
        push    ax
        push    bx
        push    dx
        mov     ax, [bp+4]
        xor     dx, dx
        mov     bx, 60
        div     bx                      ; AX = minutes, DX = secCount
        cmp     ax, 99
        jbe     .minOk
        mov     ax, 99
.minOk: push    word [bp+10]            ; minutes
        push    word [bp+8]
        push    word [bp+6]
        push    ax
        mov     ax, 2
        push    ax
        call    PutNumber
        push    word [bp+10]            ; ':'
        mov     ax, [bp+8]
        add     ax, 2
        push    ax
        mov     ah, [bp+6]
        mov     al, ':'
        push    ax
        call    SetCell
        push    word [bp+10]            ; secCount
        mov     ax, [bp+8]
        add     ax, 3
        push    ax
        push    word [bp+6]
        push    dx
        mov     ax, 2
        push    ax
        call    PutNumber
        pop     dx
        pop     bx
        pop     ax
        pop     bp
        ret     8

; DrawFrame(top, left, bottom, right, attr)  single-line frame  STACK-PARAM
DrawFrame:
        push    bp
        mov     bp, sp
        push    ax
        push    bx
        push    cx
        push    dx
        mov     bh, [bp+4]              ; attribute
        mov     dx, [bp+6]
        sub     dx, [bp+10]
        inc     dx                      ; DX = width
        mov     cx, [bp+12]             ; fill rows with spaces
.fill:  push    cx
        push    word [bp+10]
        push    dx
        mov     ah, bh
        mov     al, ' '
        push    ax
        call    RowLine
        inc     cx
        cmp     cx, [bp+8]
        jbe     .fill

        sub     dx, 2                   ; top and bottom edges
        push    word [bp+12]
        mov     ax, [bp+10]
        inc     ax
        push    ax
        push    dx
        mov     ah, bh
        mov     al, 0xC4
        push    ax
        call    RowLine
        push    word [bp+8]
        mov     ax, [bp+10]
        inc     ax
        push    ax
        push    dx
        mov     ah, bh
        mov     al, 0xC4
        push    ax
        call    RowLine

        mov     dx, [bp+8]              ; left and right edges
        sub     dx, [bp+12]
        dec     dx
        mov     ax, [bp+12]
        inc     ax
        push    ax
        push    word [bp+10]
        push    dx
        mov     ah, bh
        mov     al, 0xB3
        push    ax
        call    ColLine
        mov     ax, [bp+12]
        inc     ax
        push    ax
        push    word [bp+6]
        push    dx
        mov     ah, bh
        mov     al, 0xB3
        push    ax
        call    ColLine

        push    word [bp+12]            ; four corners
        push    word [bp+10]
        mov     ah, bh
        mov     al, 0xDA
        push    ax
        call    SetCell
        push    word [bp+12]
        push    word [bp+6]
        mov     ah, bh
        mov     al, 0xBF
        push    ax
        call    SetCell
        push    word [bp+8]
        push    word [bp+10]
        mov     ah, bh
        mov     al, 0xC0
        push    ax
        call    SetCell
        push    word [bp+8]
        push    word [bp+6]
        mov     ah, bh
        mov     al, 0xD9
        push    ax
        call    SetCell
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        pop     bp
        ret     10

; =============================================================================
;                        UTILITY SUBROUTINES
; =============================================================================

; Rnd(max) -> AX in [0, max)   linear congruential generator  STACK-PARAM
Rnd:
        push    bp
        mov     bp, sp
        push    bx
        push    dx
        mov     ax, [rngState]
        mov     bx, 25173
        mul     bx
        add     ax, 13849
        mov     [rngState], ax
        mov     al, ah                  ; high byte has the best randomness
        xor     ah, ah
        xor     dx, dx
        div     word [bp+4]
        mov     ax, dx
        pop     dx
        pop     bx
        pop     bp
        ret     2

; WaitTicks(tickCount) : wait the given number of timer tickCount            STACK-PARAM
WaitTicks:
        push    bp
        mov     bp, sp
        push    ax
        push    bx
        mov     ax, [tickCount]
.wait:  hlt
        mov     bx, [tickCount]
        sub     bx, ax
        cmp     bx, [bp+4]
        jb      .wait
        pop     bx
        pop     ax
        pop     bp
        ret     2

; ---------------- high curScore file (DOS INT 21h) ----------------
ReadBestFile:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     ax, 0x3D00              ; open for reading
        mov     dx, bestName
        int     0x21
        jc      .done
        mov     bx, ax
        mov     ah, 0x3F                ; read 6 bytes
        mov     cx, 6
        mov     dx, bestTbl
        int     0x21
        mov     ah, 0x3E                ; close
        int     0x21
.done:  pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

WriteBestFile:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     ah, 0x3C                ; create / truncate
        xor     cx, cx
        mov     dx, bestName
        int     0x21
        jc      .done
        mov     bx, ax
        mov     ah, 0x40                ; write 6 bytes
        mov     cx, 6
        mov     dx, bestTbl
        int     0x21
        mov     ah, 0x3E
        int     0x21
.done:  pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; =============================================================================
;                          STATE 0 : TITLE SCREEN
; =============================================================================
TitleScreen:
        push    ax
        push    bx
        mov     ax, (A_PAGE << 8) | ' '
        push    ax
        call    FillScreen

        mov     bx, logo1               ; 5 logo lines, 32 bytes apart
        mov     ax, LOGO_ROW
.logo:  push    ax
        push    ax
        mov     ax, LOGO_COL
        push    ax
        mov     ax, 0x1E
        push    ax
        push    bx
        call    PutLogo
        pop     ax
        add     bx, LOGO_W + 1
        inc     ax
        cmp     ax, LOGO_ROW + 5
        jb      .logo

        mov     ax, 9                   ; frame around the mode list
        push    ax
        mov     ax, 22
        push    ax
        mov     ax, 16
        push    ax
        mov     ax, 57
        push    ax
        mov     ax, 0x1B
        push    ax
        call    DrawFrame
        mov     ax, 9                   ; caption sits on the top edge
        push    ax
        mov     ax, 0x1E
        push    ax
        mov     ax, tChoose
        push    ax
        call    PutTextMid
        call    ShowLevels

        mov     ax, 18
        push    ax
        mov     ax, 0x17
        push    ax
        mov     ax, tKeys1
        push    ax
        call    PutTextMid
        mov     ax, 19
        push    ax
        mov     ax, 0x17
        push    ax
        mov     ax, tKeys2
        push    ax
        call    PutTextMid
        mov     ax, 21
        push    ax
        mov     ax, 0x1F
        push    ax
        mov     ax, tHelp
        push    ax
        call    PutTextMid
        mov     ax, 23
        push    ax
        mov     ax, 0x13
        push    ax
        mov     ax, tFooter
        push    ax
        call    PutTextMid

        call    ClearKeys
.key:   call    ReadKey
        cmp     al, K_ENTER
        je      .go
        cmp     al, K_ESC
        je      .bye
        cmp     al, K_UP
        je      .prev
        cmp     al, K_W
        je      .prev
        cmp     al, K_DOWN
        je      .nextOpt
        cmp     al, K_S
        je      .nextOpt
        cmp     al, K_1                 ; digit keys 1..3 start directly
        jb      .key
        cmp     al, K_3
        ja      .key
        sub     al, K_1
        xor     ah, ah
        mov     [pick], ax
        jmp     .go
.prev:  mov     ax, [pick]
        add     ax, 2                   ; (pick + 2) mod 3 = one up
        jmp     .wrap
.nextOpt:
        mov     ax, [pick]
        inc     ax
.wrap:  cmp     ax, 3
        jb      .set
        sub     ax, 3
.set:   mov     [pick], ax
        call    ShowLevels
        jmp     .key
.go:    mov     ax, [pick]
        mov     [level], ax
        mov     byte [appState], S_ROUND
        jmp     .out
.bye:   mov     byte [appState], S_QUIT
.out:   pop     bx
        pop     ax
        ret

; ShowLevels : draws the 3 modes (current one highlighted) + its description
ShowLevels:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        xor     cx, cx
.line:  mov     dx, 0x17                ; grey on blue
        cmp     cx, [pick]
        jne     .colour
        mov     dx, 0x3F                ; white on cyan = selected
.colour:
        mov     bx, 11
        add     bx, cx                  ; rows 11, 12, 13
        mov     si, cx
        shl     si, 1
        push    bx
        mov     ax, 24
        push    ax
        mov     ax, 32
        push    ax
        mov     ah, dl
        mov     al, ' '
        push    ax
        call    RowLine
        cmp     cx, [pick]
        jne     .plain
        push    bx                      ; arrows on both sides
        mov     ax, 25
        push    ax
        mov     ah, dl
        mov     al, 0x10
        push    ax
        call    SetCell
        push    bx
        mov     ax, 54
        push    ax
        mov     ah, dl
        mov     al, 0x11
        push    ax
        call    SetCell
.plain: push    bx
        mov     ax, 27
        push    ax
        push    dx
        push    word [lvName+si]
        call    PutText
        push    bx
        mov     ax, 40
        push    ax
        push    dx
        mov     ax, tBest
        push    ax
        call    PutText
        push    bx
        mov     ax, 47
        push    ax
        push    dx
        push    word [bestTbl+si]
        mov     ax, 5
        push    ax
        call    PutNumber
        inc     cx
        cmp     cx, 3
        jb      .line

        mov     ax, 15                  ; description line
        push    ax
        mov     ax, 23
        push    ax
        mov     ax, 34
        push    ax
        mov     ax, 0x1B20
        push    ax
        call    RowLine
        mov     si, [pick]
        shl     si, 1
        mov     ax, 15
        push    ax
        mov     ax, 0x1B
        push    ax
        push    word [lvInfo+si]
        call    PutTextMid
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; =============================================================================
;                          STATE 1 : A ROUND OF PLAY
; =============================================================================
RunRound:
        call    NewRound
.frame: call    PollKey
        or      al, al
        jz      .timeCheck
        cmp     al, K_ESC
        je      .abort
        cmp     al, K_P
        jne     .steer
        call    PauseSwitch
        jmp     .frame
.steer: xor     ah, ah
        push    ax
        call    KeyToDir
        or      ax, ax
        jz      .frame
        push    ax
        call    PushTurn
        jmp     .frame

.timeCheck:
        cmp     byte [frozen], 1
        je      .sleep
        mov     ax, [tickCount]
        sub     ax, [lastStep]
        cmp     ax, [stepWait]
        jb      .sleep
        add     [lastStep], ax          ; lastStep = tickCount
        call    TakeTurn
        call    StepViper
        or      al, al
        jnz     .crash
        jmp     .frame
.sleep: hlt
        jmp     .frame

.abort: mov     byte [clockOn], 0
        call    RecordBest
        mov     byte [appState], S_TITLE
        ret

.crash: mov     byte [clockOn], 0
        push    es
        mov     ax, SCREEN
        mov     es, ax
        mov     di, [hitAt]
        mov     word [es:di], C_CRASH
        pop     es
        mov     ax, 2*HZ                ; show the crash for 2 seconds
        push    ax
        call    WaitTicks
        mov     byte [appState], S_RESULT
        ret

; PauseSwitch : P toggles between running and frozen
PauseSwitch:
        push    ax
        push    bx
        xor     byte [frozen], 1
        mov     ax, HUD_ROW
        push    ax
        mov     ax, 72
        push    ax
        cmp     byte [frozen], 0
        je      .run
        mov     byte [clockOn], 0
        mov     ax, 0xF4                ; blinking red on grey
        mov     bx, hPause
        jmp     .show
.run:   mov     ax, [tickCount]
        mov     [lastStep], ax
        mov     byte [clockOn], 1
        mov     ax, A_HUD
        mov     bx, hClear
.show:  push    ax
        push    bx
        call    PutText
        pop     bx
        pop     ax
        ret

; NewRound : reset everything and draw the arena of the chosen mode
NewRound:
        push    ax
        push    bx
        push    cx
        push    di
        push    es
        xor     ax, ax
        mov     [clockOn], al
        mov     [frozen], al
        mov     [bonusOn], al
        mov     [secFrac], al
        mov     [curScore], ax
        mov     [secCount], ax
        mov     [eatCount], ax
        mov     [turnCount], ax
        mov     [bonusLeft], ax
        mov     word [heading], GO_RIGHT
        mov     bx, [level]
        shl     bx, 1
        mov     ax, [lvStart+bx]
        mov     [stepWait], ax

        mov     ax, C_EMPTY
        push    ax
        call    FillScreen
        call    BuildBorder
        call    BuildLevel
        call    DrawHud

        mov     word [vLen], 4          ; viper: 4 cells, row 11, cols 8..11
        mov     word [vHead], 3
        mov     ax, SCREEN
        mov     es, ax
        xor     bx, bx
        mov     cx, 8
.body:  mov     ax, START_ROW
        push    ax
        push    cx
        call    CellAddr
        mov     [trail+bx], ax
        mov     di, ax
        mov     word [es:di], C_SKIN
        add     bx, 2
        inc     cx
        cmp     cx, 12
        jb      .body
        mov     word [es:di], C_HEAD

        call    SpawnFood
        call    RefreshHud
        mov     ax, HUD_ROW
        push    ax
        mov     ax, 65
        push    ax
        mov     ax, A_HUDNUM
        push    ax
        xor     ax, ax
        push    ax
        call    PutClock

        call    ClearKeys
        mov     ax, [tickCount]
        mov     [lastStep], ax
        mov     byte [clockOn], 1       ; background clock starts now
        pop     es
        pop     di
        pop     cx
        pop     bx
        pop     ax
        ret

; StepViper : moves the viper one cell.
;   returns AL = 0 (still alive) or 1 (crashed)
;   trail[] is a ring of video offsets: head at vHead, tail vLen-1 slots back
StepViper:
        push    bx
        push    dx
        push    si
        push    di
        push    es
        mov     ax, SCREEN
        mov     es, ax
        xor     dl, dl                  ; DL: 0 nothing, 1 diamond, 2 sun

        mov     bx, [vHead]
        shl     bx, 1
        mov     si, [trail+bx]          ; SI = head now
        mov     di, si
        add     di, [heading]           ; DI = where the head goes

        mov     al, [es:di]
        cmp     al, CH_FOOD
        je      .diamond
        cmp     al, CH_BONUS
        jne     .shift
        mov     word [es:di], C_EMPTY   ; sun: points only, no growth
        mov     byte [bonusOn], 0
        mov     bx, [level]
        shl     bx, 1
        mov     ax, [lvBonus+bx]
        add     [curScore], ax
        mov     dl, 2

.shift: mov     bx, [vHead]             ; normal move: tail cell is freed
        sub     bx, [vLen]
        inc     bx
        jns     .slot
        add     bx, MAXLEN
.slot:  shl     bx, 1
        mov     bx, [trail+bx]
        mov     word [es:bx], C_EMPTY
        mov     al, [es:di]
        cmp     al, ' '
        je      .place
        mov     [hitChar], al           ; crashed into something
        mov     [hitAt], di
        mov     al, 1
        jmp     .leave

.diamond:
        inc     word [vLen]             ; tail stays -> one cell longer
        mov     bx, [level]
        shl     bx, 1
        mov     ax, [lvValue+bx]
        add     [curScore], ax
        inc     word [eatCount]
        test    word [eatCount], 1      ; every 2nd diamond: faster
        jnz     .fed
        mov     ax, [stepWait]
        cmp     ax, [lvFloor+bx]
        jbe     .fed
        dec     word [stepWait]
.fed:   mov     dl, 1

.place: mov     word [es:si], C_SKIN    ; old head -> body
        mov     word [es:di], C_HEAD
        mov     bx, [vHead]
        inc     bx
        cmp     bx, MAXLEN
        jb      .store
        xor     bx, bx
.store: mov     [vHead], bx
        shl     bx, 1
        mov     [trail+bx], di

        cmp     dl, 1
        jne     .hud
        call    SpawnFood
        push    dx                      ; sun after every BONUS_EVERY diamonds
        mov     ax, [eatCount]
        xor     dx, dx
        mov     bx, BONUS_EVERY
        div     bx
        mov     ax, dx
        pop     dx
        or      ax, ax
        jnz     .hud
        cmp     byte [bonusOn], 0
        jne     .hud
        call    SpawnBonus
.hud:   or      dl, dl
        jz      .alive
        call    RefreshHud
.alive: xor     al, al
.leave: pop     es
        pop     di
        pop     si
        pop     dx
        pop     bx
        ret

; FreeCell(avoidRow) -> AX = video offset of a random empty arena cell.
;   If avoidRow is not 0, rows avoidRow-1 .. avoidRow+1 are never chosen.
FreeCell:                                                       ; STACK-PARAM
        push    bp
        mov     bp, sp
        push    dx
        push    di
        push    es
        mov     ax, SCREEN
        mov     es, ax
.again: mov     ax, ARENA_ROWS
        push    ax
        call    Rnd
        add     ax, ARENA_TOP
        mov     dx, ax                  ; DX = row
        mov     ax, [bp+4]
        or      ax, ax
        jz      .column
        mov     di, dx
        sub     di, ax
        inc     di                      ; row-avoid+1 in 0..2 -> too close
        cmp     di, 2
        jbe     .again
.column:
        mov     ax, ARENA_COLS
        push    ax
        call    Rnd
        add     ax, ARENA_LEFT
        push    dx
        push    ax
        call    CellAddr
        mov     di, ax
        cmp     word [es:di], C_EMPTY
        jne     .again
        mov     ax, di
        pop     es
        pop     di
        pop     dx
        pop     bp
        ret     2

; SpawnFood : new diamond somewhere free
SpawnFood:
        push    ax
        push    di
        push    es
        xor     ax, ax
        push    ax
        call    FreeCell
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     word [es:di], C_FOOD
        mov     [foodAt], di
        pop     es
        pop     di
        pop     ax
        ret

; SpawnBonus : a sun that the timer job removes after BONUS_TIME ticks
SpawnBonus:
        push    ax
        push    di
        push    es
        xor     ax, ax
        push    ax
        call    FreeCell
        mov     di, ax
        mov     ax, SCREEN
        mov     es, ax
        mov     word [es:di], C_BONUS
        mov     [bonusAt], di
        mov     word [bonusLeft], BONUS_TIME
        mov     byte [bonusOn], 1       ; set last: the timer job may run now
        pop     es
        pop     di
        pop     ax
        ret

; BuildBorder : frame of the arena, rows 0..23
BuildBorder:
        push    ax
        push    bx
        xor     bx, bx                  ; top (row 0) and bottom (row 23)
.edge:  push    bx
        xor     ax, ax
        push    ax
        mov     ax, 80
        push    ax
        mov     ax, C_BORDER
        push    ax
        call    RowLine
        add     bx, 23
        cmp     bx, 23
        je      .edge
        xor     bx, bx                  ; left (col 0) and right (col 79)
.side:  mov     ax, 1
        push    ax
        push    bx
        mov     ax, 22
        push    ax
        mov     ax, C_BORDER
        push    ax
        call    ColLine
        add     bx, 79
        cmp     bx, 79
        je      .side
        pop     bx
        pop     ax
        ret

; ---- arena layouts: kind ('H' or 'V'), row, col, length ... 0 = end ----
mapMedium   db 'H', 6,12,20,   'H', 6,48,20,   'H',17,12,20,   'H',17,48,20,   0
mapHard     db 'H', 5, 8,26,   'H', 5,46,26,   'H',17, 8,26,   'H',17,46,26
            db 'V', 1,39, 4,   'V',19,39, 4,   'V', 8,66, 7,   0
lvMap       dw 0, mapMedium, mapHard
lvRocks     dw 0, 0, 16         ; random single blocks

; BuildLevel : draws the layout of the current mode from the tables above
BuildLevel:
        push    ax
        push    bx
        push    cx
        push    si
        push    di
        push    es
        mov     bx, [level]
        shl     bx, 1
        mov     si, [lvMap+bx]
        or      si, si
        jz      .rocks
.piece: lodsb                           ; kind
        or      al, al
        jz      .rocks
        mov     cl, al
        xor     ah, ah
        lodsb                           ; row
        push    ax
        lodsb                           ; col
        push    ax
        lodsb                           ; length
        push    ax
        mov     ax, C_BLOCK
        push    ax
        cmp     cl, 'H'
        jne     .vert
        call    RowLine
        jmp     .piece
.vert:  call    ColLine
        jmp     .piece

.rocks: mov     cx, [lvRocks+bx]
        jcxz    .done
        mov     ax, SCREEN
        mov     es, ax
.rock:  mov     ax, START_ROW           ; keep the starting lane free
        push    ax
        call    FreeCell
        mov     di, ax
        mov     word [es:di], C_BLOCK
        loop    .rock
.done:  pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        pop     ax
        ret

; ---- HUD labels: column, text ... 0 = end ----
hudTbl      dw 8, hMode,  21, hPts,  32, hBest,  44, hSize,  55, hLv,  62, hTime,  0

; DrawHud : grey status line at the bottom with all labels
DrawHud:
        push    ax
        push    bx
        push    si
        mov     ax, HUD_ROW
        push    ax
        xor     ax, ax
        push    ax
        mov     ax, 80
        push    ax
        mov     ax, (A_HUD << 8) | ' '
        push    ax
        call    RowLine
        mov     ax, HUD_ROW
        push    ax
        xor     ax, ax
        push    ax
        mov     ax, 0x4F
        push    ax
        mov     ax, hTitle
        push    ax
        call    PutText

        mov     si, hudTbl
.label: mov     ax, [si]
        or      ax, ax
        jz      .mode
        mov     bx, HUD_ROW
        push    bx
        push    ax
        mov     ax, A_HUD
        push    ax
        push    word [si+2]
        call    PutText
        add     si, 4
        jmp     .label

.mode:  mov     ax, HUD_ROW
        push    ax
        mov     ax, 14
        push    ax
        mov     ax, A_HUDNUM
        push    ax
        mov     bx, [level]
        shl     bx, 1
        push    word [lvName+bx]
        call    PutText
        pop     si
        pop     bx
        pop     ax
        ret

; RefreshHud : points, best, size and speed level
RefreshHud:
        push    ax
        push    bx
        mov     ax, HUD_ROW
        push    ax
        mov     ax, 26
        push    ax
        mov     ax, A_HUDNUM
        push    ax
        push    word [curScore]
        mov     ax, 5
        push    ax
        call    PutNumber

        mov     bx, [level]
        shl     bx, 1
        mov     ax, [bestTbl+bx]        ; best shown = max(record, current)
        cmp     ax, [curScore]
        jae     .best
        mov     ax, [curScore]
.best:  mov     bx, HUD_ROW
        push    bx
        mov     bx, 38
        push    bx
        mov     bx, A_HUDNUM
        push    bx
        push    ax
        mov     ax, 5
        push    ax
        call    PutNumber

        mov     ax, HUD_ROW
        push    ax
        mov     ax, 50
        push    ax
        mov     ax, A_HUDNUM
        push    ax
        push    word [vLen]
        mov     ax, 4
        push    ax
        call    PutNumber

        mov     bx, [level]             ; speed level = start - wait + 1
        shl     bx, 1
        mov     ax, [lvStart+bx]
        sub     ax, [stepWait]
        inc     ax
        mov     bx, HUD_ROW
        push    bx
        mov     bx, 59
        push    bx
        mov     bx, A_HUDNUM
        push    bx
        push    ax
        mov     ax, 2
        push    ax
        call    PutNumber
        pop     bx
        pop     ax
        ret

; =============================================================================
;                          STATE 2 : RESULT SCREEN
; =============================================================================
; RecordBest : keep the score if it beats the mode's record, save to disk
RecordBest:
        push    ax
        push    bx
        mov     byte [gotBest], 0
        mov     bx, [level]
        shl     bx, 1
        mov     ax, [curScore]
        cmp     ax, [bestTbl+bx]
        jbe     .done
        mov     [bestTbl+bx], ax
        mov     byte [gotBest], 1
        call    WriteBestFile
.done:  pop     bx
        pop     ax
        ret

; StatLine(row, labelPtr) : grey label in the result window          STACK-PARAM
StatLine:
        push    bp
        mov     bp, sp
        push    ax
        push    word [bp+6]
        mov     ax, 27
        push    ax
        mov     ax, 0x5B
        push    ax
        push    word [bp+4]
        call    PutText
        pop     ax
        pop     bp
        ret     4

EndScreen:
        push    ax
        push    bx
        call    RecordBest
        mov     ax, 7                   ; magenta window
        push    ax
        mov     ax, 20
        push    ax
        mov     ax, 17
        push    ax
        mov     ax, 59
        push    ax
        mov     ax, 0x5F
        push    ax
        call    DrawFrame
        mov     ax, 7
        push    ax
        mov     ax, 0x5E
        push    ax
        mov     ax, eTitle
        push    ax
        call    PutTextMid

        mov     ax, eSelf               ; what ended the round
        cmp     byte [hitChar], CH_BORDER
        jne     .notBorder
        mov     ax, eWall
.notBorder:
        cmp     byte [hitChar], CH_BLOCK
        jne     .why
        mov     ax, eBlock
.why:   mov     bx, 9
        push    bx
        mov     bx, 0x5F
        push    bx
        push    ax
        call    PutTextMid

        mov     ax, 11
        push    ax
        mov     ax, ePts
        push    ax
        call    StatLine
        mov     ax, 11
        push    ax
        mov     ax, 44
        push    ax
        mov     ax, 0x5E
        push    ax
        push    word [curScore]
        mov     ax, 5
        push    ax
        call    PutNumber
        mov     ax, 12
        push    ax
        mov     ax, eSize
        push    ax
        call    StatLine
        mov     ax, 12
        push    ax
        mov     ax, 44
        push    ax
        mov     ax, 0x5F
        push    ax
        push    word [vLen]
        mov     ax, 5
        push    ax
        call    PutNumber
        mov     ax, 13
        push    ax
        mov     ax, eTime
        push    ax
        call    StatLine
        mov     ax, 13
        push    ax
        mov     ax, 44
        push    ax
        mov     ax, 0x5F
        push    ax
        push    word [secCount]
        call    PutClock

        cmp     byte [gotBest], 1
        jne     .oldBest
        mov     ax, 15
        push    ax
        mov     ax, 0xDE                ; blinking yellow on magenta
        push    ax
        mov     ax, eRecord
        push    ax
        call    PutTextMid
        jmp     .help
.oldBest:
        mov     ax, 15
        push    ax
        mov     ax, eBest
        push    ax
        call    StatLine
        mov     bx, [level]
        shl     bx, 1
        mov     ax, 15
        push    ax
        mov     ax, 44
        push    ax
        mov     ax, 0x5F
        push    ax
        push    word [bestTbl+bx]
        mov     ax, 5
        push    ax
        call    PutNumber
.help:  mov     ax, 17                  ; key help on the bottom edge
        push    ax
        mov     ax, 0x5E
        push    ax
        mov     ax, eHelp
        push    ax
        call    PutTextMid

        call    ClearKeys
.key:   call    ReadKey
        cmp     al, K_ENTER
        je      .again
        cmp     al, K_ESC
        je      .title
        cmp     al, K_M
        je      .title
        jmp     .key
.again: mov     byte [appState], S_ROUND
        jmp     .out
.title: mov     byte [appState], S_TITLE
.out:   pop     bx
        pop     ax
        ret

; =============================================================================
;          the viper's body: ring buffer of screen offsets (keep last)
; =============================================================================
trail:  times MAXLEN dw 0
