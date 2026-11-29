; =============================================================================
;  EL2003 - Computer Organization and Assembly Language
;  SEMESTER PROJECT : SUPER MARIO ENGINE
;  16-bit real mode, VGA mode 13h (320x200x256), single-segment .COM program
; -----------------------------------------------------------------------------
;  Build :  nasm mario.asm -f bin -O0 -o MARIO.COM
;  Run   :  DOSBox 0.74-3  ->  mount c <folder>,  c:,  MARIO
;  Keys  :  Left/Right = move   Left Shift = run   Space = jump (hold = higher)
;           Up/Down + Enter = menu   P = pause   Esc = back / exit
;  Debug :  T = set clock to 5 seconds,  C = set coins to 99   (listed in README)
; -----------------------------------------------------------------------------
;  Calling convention used by every procedure
;    * arguments are pushed on the stack from the LAST to the FIRST, so the first
;      argument is at [bp+4], the second at [bp+6] ... ; the procedure removes
;      them itself with "ret 2*n"
;    * every procedure saves and restores all registers it changes, except the
;      register that carries its result (documented in its header)
; =============================================================================

[org 0x0100]
cpu 186

        jmp  near main_entry

; =============================================================================
;  MODULE 1 : constants (Appendix A) and helper macros
; =============================================================================
SCREEN_W        equ 320
SCREEN_H        equ 200
PLAY_H          equ 192                 ; bottom 8 pixel rows stay black
TILE            equ 16
MAP_COLS        equ 60
MAP_ROWS        equ 12
MAP_BYTES       equ 720                 ; 60 * 12
WORLD_W         equ 960                 ; 60 * 16 pixels
CAMERA_MAX      equ 640                 ; WORLD_W - SCREEN_W
HERO_MAX_X      equ 944                 ; furthest left edge of Mario
HERO_START_X    equ 32
GROUND_Y        equ 160                 ; feet position of a body standing on row 10
BUFFER_PARAS    equ 4000
POLE_COL        equ 55                  ; map column of the flag pole
POLE_BASE_Y     equ 144                 ; top of the base block under the pole                ; 64,000 bytes for the frame buffer

; ---- palette indices (the colours themselves are written to the DAC in set_palette)
C_BLACK         equ 0
C_OUTLINE       equ 1
C_WHITE         equ 2
C_RED           equ 3
C_BLUE          equ 4
C_SKIN          equ 5
C_BROWN         equ 6
C_DBROWN        equ 7
C_GREEN         equ 8
C_LGREEN        equ 9
C_YELLOW        equ 10
C_ORANGE        equ 11
C_BRICK         equ 12
C_TAN           equ 13
C_GRAY          equ 14
C_LGRAY         equ 15
C_DGREEN        equ 16
C_SKY           equ 17
C_DGRAY         equ 18
PALETTE_COUNT   equ 19

; ---- keyboard scan codes (Appendix A.3) and the two debug keys
KEY_ESC         equ 01h
KEY_T           equ 14h
KEY_P           equ 19h
KEY_ENTER       equ 1Ch
KEY_C           equ 2Eh
KEY_LSHIFT      equ 2Ah
KEY_SPACE       equ 39h
KEY_UP          equ 48h
KEY_LEFT        equ 4Bh
KEY_RIGHT       equ 4Dh
KEY_DOWN        equ 50h

; ---- game states (index into state_table)
ST_TITLE        equ 0
ST_PLAYING      equ 1
ST_PAUSED       equ 2
ST_DYING        equ 3
ST_LIFE_LOST    equ 4
ST_WIN          equ 5
ST_COMPLETE     equ 6
ST_GAME_OVER    equ 7
ST_EXIT         equ 8

; ---- tile codes (Appendix A.2, code 13 is an extra: the top of the flag pole)
T_SKY           equ 0
T_GROUND        equ 1
T_BRICK         equ 2
T_Q_COIN        equ 3
T_Q_MUSH        equ 4
T_EMPTY         equ 5
T_STAIR         equ 10
T_COIN          equ 11
T_POLE          equ 12
T_POLE_TOP      equ 13

; ---- body record: used for Mario and for every enemy / shell / mushroom
B_X             equ 0                   ; left edge of the hit box, whole pixels
B_Y             equ 2                   ; feet = pixel row just below the hit box
B_W             equ 4                   ; hit box width
B_H             equ 6                   ; hit box height
B_VX            equ 8                   ; signed 8.8 horizontal speed
B_VY            equ 10                  ; signed 8.8 vertical speed
B_FX            equ 12                  ; fraction byte of x
B_FY            equ 13                  ; fraction byte of y
B_GND           equ 14                  ; 1 = standing on solid ground
B_WALL          equ 15                  ; 1 = blocked by a wall this frame
B_HEAD          equ 16                  ; map offset hit by the head, 0FFFFh = none
B_KIND          equ 18                  ; K_xxx
B_STATE         equ 19                  ; E_xxx
B_TIMER         equ 20                  ; flat timer / kick grace timer
B_SIZE          equ 22
ENEMY_SLOTS     equ 8                   ; slots 0-5 level enemies, 6-7 mushrooms
LEVEL_ENEMIES   equ 6

K_GOOMBA        equ 1
K_KOOPA         equ 2
K_MUSHROOM      equ 3
E_OFF           equ 0
E_WALK          equ 1
E_FLAT          equ 2
E_SHELL         equ 3                   ; stationary shell
E_SLIDE         equ 4                   ; sliding shell
E_WAIT          equ 5                   ; placed in the level, not yet activated

; ---- physics, 8.8 fixed point (Appendix A.5; jump speed tuned to 3.8 tiles)
WALK_ACCEL      equ 0020h
BRAKE_BONUS     equ 0010h               ; extra slowing when pressing the other way
FRICTION        equ 0010h
WALK_MAX        equ 0180h
RUN_MAX         equ 0280h
GRAVITY         equ 0040h
JUMP_SPEED      equ 0FA60h              ; -5.625 px/frame (rises 60.5 px = 3.8 tiles)
JUMP_CUTOFF     equ 0FE00h              ; -2.0
FALL_MAX        equ 0400h
STOMP_BOUNCE    equ 0FD00h              ; -3.0
STOMP_BOUNCE_HI equ 0FC00h              ; -4.0 when Space is held
DEATH_HOP       equ 0FB00h              ; about 48 pixels up
GOOMBA_SPEED    equ 0080h
KOOPA_SPEED     equ 00C0h
SHELL_SPEED     equ 0300h
MUSHROOM_SPEED  equ 0100h

; ---- timing (30 ticks per second)
PIT_DIVISOR     equ 39773               ; 1,193,182 / 39,773 = 30.0 Hz
TICKS_PER_SEC   equ 30
INVULN_FRAMES   equ 60                  ; 2 s blinking after a hit
DEATH_FRAMES    equ 45                  ; 1.5 s death animation
LOST_FRAMES     equ 60                  ; 2 s life-lost screen
WIN_FRAMES      equ 60                  ; 1 s slide + 1 s walk
FLAT_FRAMES     equ 30                  ; 1 s flat Goomba
KICK_GRACE      equ 8                   ; frames a kicked shell ignores Mario
POP_FRAMES      equ 14                  ; length of the coin pop-up animation
LEVEL_TIME      equ 300
START_LIVES     equ 3
MAX_LIVES       equ 99
MAX_SCORE_HI    equ 000Fh               ; 999,999 = 000F:423F
MAX_SCORE_LO    equ 423Fh

; ---- PENTER / PLEAVE: standard frame with every register saved
;      After PENTER the arguments are at [bp+4], [bp+6] ...  and local
;      variables can be placed from [bp-14] downward (after SUB SP,n).
%macro PENTER 0
        push bp
        mov  bp,sp
        push ax
        push bx
        push cx
        push dx
        push si
        push di
%endmacro
%macro PLEAVE 1
        pop  di
        pop  si
        pop  dx
        pop  cx
        pop  bx
        pop  ax
        pop  bp
        ret  %1
%endmacro
; same pair for procedures that return a value in AX (AX is not saved)
%macro PENTERX 0
        push bp
        mov  bp,sp
        push bx
        push cx
        push dx
        push si
        push di
%endmacro
%macro PLEAVEX 1
        pop  di
        pop  si
        pop  dx
        pop  cx
        pop  bx
        pop  bp
        ret  %1
%endmacro

; ---- call shortcuts: push the arguments (last first) and call
%macro FILL 5                           ; FILL x,y,w,h,colour
        push %5
        push %4
        push %3
        push %2
        push %1
        call fill_rect
%endmacro
%macro TEXT 5                           ; TEXT x,y,string,colour,scale
        push %5
        push %4
        push %3
        push %2
        push %1
        call draw_text
%endmacro
%macro SPRITE 4                         ; SPRITE x,y,picture,flags
        push %4
        push %3
        push %2
        push %1
        call draw_sprite
%endmacro
%macro ADDPTS 1                         ; ADDPTS points
        push word %1
        call add_score
%endmacro

; =============================================================================
;  MODULE 1 / 15 : program entry and clean exit
;  Inputs : DOS .COM start-up      Outputs : returns to DOS with exit code 0
; =============================================================================
main_entry:
        cli                             ; put the stack inside our own program
        mov  ax,cs
        mov  ss,ax
        mov  sp,stack_top
        mov  ds,ax
        mov  es,ax
        sti

        ; give back the rest of the 64 KB block, then ask DOS for the frame
        ; buffer: 4000 paragraphs = 64,000 bytes in a segment of its own
        mov  bx,program_end
        add  bx,15
        mov  cl,4
        shr  bx,cl                      ; paragraphs the program really needs
        mov  ah,4Ah
        int  21h
        jc   .no_memory
        mov  bx,BUFFER_PARAS
        mov  ah,48h
        int  21h
        jc   .no_memory
        mov  [buf_seg],ax

        mov  ah,0Fh                     ; remember the current video mode
        int  10h
        mov  [saved_mode],al
        mov  ax,0013h                   ; VGA 320 x 200, 256 colours
        int  10h
        call set_palette
        call prepare_data               ; turn the text pictures into colour bytes
        call install_handlers
        call new_game
        mov  word [game_state],ST_TITLE
        mov  word [prev_state],0FFFFh

; ---- the main loop: one pass = one frame (Section 5.13)
.frame:
        call wait_for_tick              ; step 1
        call read_keys                  ; step 2
        mov  bx,[game_state]
        cmp  bx,[prev_state]
        je   .same_state
        mov  [prev_state],bx            ; new state: forget key presses made
        call clear_new_keys             ; while the previous state was running
.same_state:
        cmp  bx,ST_EXIT
        je   .leave
        shl  bx,1
        call word [state_table+bx]           ; run the state (steps 3 to 8 when playing)
        cmp  word [game_state],ST_EXIT
        je   .leave
        call draw_frame                 ; steps 9 and 10
        jmp  .frame

.leave:
        call restore_handlers           ; vectors and timer rate back to normal
        xor  ah,ah
        mov  al,[saved_mode]
        int  10h                        ; text mode again
        mov  ax,[buf_seg]
        mov  es,ax
        mov  ah,49h                     ; free the frame buffer
        int  21h
        mov  ax,4C00h
        int  21h

.no_memory:                             ; failure happens before any hooking
        mov  dx,msg_no_memory
        mov  ah,09h
        int  21h
        mov  ax,4C01h
        int  21h

; =============================================================================
;  MODULE 7 / 8 : interrupt handlers
; =============================================================================

; -----------------------------------------------------------------------------
;  install_handlers
;  Purpose : save the DOS keyboard (09h) and timer (08h) vectors, install ours
;            and speed the PIT up to 30 ticks per second.
;  Inputs  : none      Outputs : old_int09, old_int08, new vectors, PIT rate
;  Changes : no register
; -----------------------------------------------------------------------------
install_handlers:
        PENTER
        push es
        mov  ax,3509h                   ; get vector 09h  -> ES:BX
        int  21h
        mov  [old_int09],bx
        mov  [old_int09+2],es
        mov  ax,3508h                   ; get vector 08h
        int  21h
        mov  [old_int08],bx
        mov  [old_int08+2],es
        mov  dx,keyboard_isr            ; set vector 09h to our routine
        mov  ax,2509h
        int  21h
        mov  dx,timer_isr
        mov  ax,2508h
        int  21h
        cli                             ; PIT channel 0, mode 3, new divisor
        mov  al,36h
        out  43h,al
        mov  ax,PIT_DIVISOR
        out  40h,al
        mov  al,ah
        out  40h,al
        sti
        pop  es
        PLEAVE 0

; -----------------------------------------------------------------------------
;  restore_handlers
;  Purpose : put the original vectors and the normal 18.2 Hz timer back.
;  Inputs  : old_int09, old_int08      Outputs : DOS state as before the game
;  Changes : no register
; -----------------------------------------------------------------------------
restore_handlers:
        PENTER
        push ds
        mov  dx,[old_int09]
        mov  ds,[old_int09+2]
        mov  ax,2509h
        int  21h
        pop  ds
        push ds
        mov  dx,[old_int08]
        mov  ds,[old_int08+2]
        mov  ax,2508h
        int  21h
        pop  ds
        cli                             ; divisor 0 means 65,536 = 18.2 Hz
        mov  al,36h
        out  43h,al
        xor  al,al
        out  40h,al
        out  40h,al
        sti
        PLEAVE 0

; -----------------------------------------------------------------------------
;  keyboard_isr  (INT 09h)
;  Purpose : read the scan code from port 60h and keep the 128-byte key table.
;            0E0h (extended prefix) is ignored, 0E1h skips the 5 bytes of the
;            Pause key. A code with bit 7 set is a key release.
;  Inputs  : port 60h      Outputs : key_held[], key_new[], EOI to the PIC
;  Changes : no register (IRET)
; -----------------------------------------------------------------------------
keyboard_isr:
        push ax
        push bx
        in   al,60h
        cmp  byte [cs:skip_codes],0     ; inside a Pause sequence?
        je   .not_skipping
        dec  byte [cs:skip_codes]
        jmp  .acknowledge
.not_skipping:
        cmp  al,0E1h
        jne  .not_pause
        mov  byte [cs:skip_codes],5
        jmp  .acknowledge
.not_pause:
        cmp  al,0E0h                    ; extra byte before the arrow keys
        je   .acknowledge
        xor  bh,bh
        mov  bl,al
        and  bl,7Fh                     ; key number without the release bit
        test al,80h
        jnz  .released
        cmp  byte [cs:key_held+bx],0    ; ignore the repeat of a held key
        jne  .acknowledge
        mov  byte [cs:key_held+bx],1
        mov  byte [cs:key_new+bx],1     ; remember the fresh press
        jmp  .acknowledge
.released:
        mov  byte [cs:key_held+bx],0
.acknowledge:
        in   al,61h                     ; tell the keyboard controller we are done
        mov  ah,al
        or   al,80h
        out  61h,al
        mov  al,ah
        out  61h,al
        mov  al,20h                     ; end of interrupt
        out  20h,al
        pop  bx
        pop  ax
        iret

; -----------------------------------------------------------------------------
;  timer_isr  (INT 08h)
;  Purpose : count one game tick; chain to the BIOS handler 18.2 times a second
;            (every time the divisor sum overflows 65,536) so the DOS clock
;            keeps the right time.
;  Inputs  : IRQ 0     Outputs : tick_count, optional chain to the old handler
;  Changes : no register (IRET or far jump to the old handler)
; -----------------------------------------------------------------------------
timer_isr:
        push ax
        inc  word [cs:tick_count]
        mov  ax,[cs:bios_sum]
        add  ax,PIT_DIVISOR
        mov  [cs:bios_sum],ax
        jc   .chain
        mov  al,20h                     ; no chaining: send the EOI ourselves
        out  20h,al
        pop  ax
        iret
.chain:
        pop  ax
        jmp  far [cs:old_int08]         ; the BIOS handler sends the EOI

; -----------------------------------------------------------------------------
;  wait_for_tick
;  Purpose : sleep until the timer interrupt has counted at least one tick.
;  Inputs  : tick_count      Outputs : last_tick, frame_ticks (ticks per frame)
;  Changes : no register
; -----------------------------------------------------------------------------
wait_for_tick:
        push ax
.again:
        cli
        mov  ax,[tick_count]
        cmp  ax,[last_tick]
        jne  .got_one
        sti
        hlt                             ; wake up on the next interrupt
        jmp  .again
.got_one:
        push ax
        sub  ax,[last_tick]
        mov  [frame_ticks],ax
        pop  ax
        mov  [last_tick],ax
        sti
        pop  ax
        ret

; -----------------------------------------------------------------------------
;  read_keys
;  Purpose : snapshot the key table for this frame. frame_keys = keys held,
;            pressed = keys that went down since the previous frame.
;  Inputs  : key_held[], key_new[]      Outputs : frame_keys[], pressed[]
;  Changes : no register
; -----------------------------------------------------------------------------
read_keys:
        PENTER
        push es
        push ds
        pop  es
        cld
        cli                             ; copy both tables as one snapshot
        mov  si,key_held
        mov  di,frame_keys
        mov  cx,64
        rep  movsw
        mov  si,key_new
        mov  di,pressed
        mov  cx,64
        rep  movsw
        mov  di,key_new                 ; the fresh-press flags are consumed
        mov  cx,64
        xor  ax,ax
        rep  stosw
        sti
        pop  es
        PLEAVE 0

; -----------------------------------------------------------------------------
;  clear_new_keys
;  Purpose : forget presses that happened before a state change, so one Enter
;            press cannot act in two screens.
;  Inputs  : none     Outputs : pressed[] and key_new[] cleared
;  Changes : no register
; -----------------------------------------------------------------------------
clear_new_keys:
        PENTER
        push es
        push ds
        pop  es
        cld
        mov  di,pressed
        mov  cx,64
        xor  ax,ax
        rep  stosw
        mov  di,key_new
        mov  cx,64
        rep  stosw
        pop  es
        PLEAVE 0

; =============================================================================
;  MODULE 2 : video mode, palette and the drawing primitives
; =============================================================================

; -----------------------------------------------------------------------------
;  set_palette
;  Purpose : write the game colours (6-bit RGB) into the VGA DAC, ports 3C8h/3C9h.
;  Inputs  : palette_table      Outputs : DAC entries 0 .. PALETTE_COUNT-1
;  Changes : no register
; -----------------------------------------------------------------------------
set_palette:
        PENTER
        mov  si,palette_table
        mov  dx,3C8h
        xor  al,al                      ; start with colour 0
        out  dx,al
        inc  dx                         ; 3C9h = data port (R, G, B in turn)
        mov  cx,PALETTE_COUNT*3
        cld
.next:  lodsb
        out  dx,al
        loop .next
        PLEAVE 0

; -----------------------------------------------------------------------------
;  convert_text(source, count, pairs)
;  Purpose : turn a block of picture characters into colour or tile numbers.
;            "pairs" is a list of (character, number) byte pairs ended by a 0
;            character. A 256-byte lookup table is built once, then every
;            byte is replaced through it (XLAT-style indexed access).
;  Inputs  : [bp+4] = source address, [bp+6] = byte count, [bp+8] = pairs list
;  Outputs : the block is converted in place
;  Changes : no register
; -----------------------------------------------------------------------------
convert_text:
        PENTER
        push es
        push ds
        pop  es
        cld
        mov  di,lookup_table            ; empty table: everything becomes 0
        mov  cx,128
        xor  ax,ax
        rep  stosw
        mov  si,[bp+8]
.load_pair:
        lodsb                           ; the character
        or   al,al
        jz   .table_ready
        xor  bh,bh
        mov  bl,al
        lodsb                           ; the number it stands for
        mov  [lookup_table+bx],al
        jmp  .load_pair
.table_ready:
        mov  si,[bp+4]
        mov  cx,[bp+6]
.convert:
        mov  bl,[si]
        xor  bh,bh
        mov  al,[lookup_table+bx]
        mov  [si],al
        inc  si
        loop .convert
        pop  es
        PLEAVE 6

; -----------------------------------------------------------------------------
;  prepare_data
;  Purpose : convert all sprite / tile pictures to palette indices and the
;            level picture to tile codes. Runs once at start-up.
;  Inputs  : art_begin..art_end, original_map     Outputs : same, converted
;  Changes : no register
; -----------------------------------------------------------------------------
prepare_data:
        PENTER
        push word art_pairs
        mov  ax,art_end
        sub  ax,art_begin               ; number of picture bytes (runtime subtraction)
        push ax
        push word art_begin
        call convert_text
        push word map_pairs
        push word MAP_BYTES
        push word original_map
        call convert_text
        PLEAVE 0

; -----------------------------------------------------------------------------
;  put_pixel(x, y, colour)
;  Purpose : plot one pixel in the frame buffer; ignored if off screen.
;            offset = y*320 + x = (y shl 8) + (y shl 6) + x
;  Inputs  : [bp+4] = x, [bp+6] = y, [bp+8] = colour     Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
put_pixel:
        PENTER
        push es
        mov  bx,[bp+4]
        cmp  bx,SCREEN_W                ; unsigned test also rejects x < 0
        jae  .done
        mov  ax,[bp+6]
        cmp  ax,SCREEN_H
        jae  .done
        mov  cx,ax
        shl  ax,8                       ; y * 256
        shl  cx,6                       ; y * 64
        add  ax,cx
        add  ax,bx
        mov  di,ax
        mov  es,[buf_seg]
        mov  al,[bp+8]
        mov  [es:di],al
.done:  pop  es
        PLEAVE 6

; -----------------------------------------------------------------------------
;  fill_rect(x, y, w, h, colour)
;  Purpose : fill a rectangle in the frame buffer, clipped to the screen,
;            one REP STOSB per row.
;  Inputs  : [bp+4]=x [bp+6]=y [bp+8]=w [bp+10]=h [bp+12]=colour
;  Outputs : frame buffer          Changes : no register
; -----------------------------------------------------------------------------
fill_rect:
        PENTER
        sub  sp,2                       ; [bp-14] = rows left
        push es
        mov  bx,[bp+4]                  ; left
        mov  si,[bp+6]                  ; top
        mov  dx,bx
        add  dx,[bp+8]                  ; right
        mov  ax,si
        add  ax,[bp+10]                 ; bottom
        cmp  bx,0                       ; clip the four sides
        jge  .c1
        xor  bx,bx
.c1:    cmp  dx,SCREEN_W
        jle  .c2
        mov  dx,SCREEN_W
.c2:    cmp  si,0
        jge  .c3
        xor  si,si
.c3:    cmp  ax,SCREEN_H
        jle  .c4
        mov  ax,SCREEN_H
.c4:    sub  dx,bx                      ; width after clipping
        jle  .done
        sub  ax,si                      ; height after clipping
        jle  .done
        mov  [bp-14],ax
        mov  di,si                      ; di = top*320 + left
        shl  di,8
        mov  cx,si
        shl  cx,6
        add  di,cx
        add  di,bx
        mov  es,[buf_seg]
        mov  al,[bp+12]
        mov  bx,SCREEN_W
        sub  bx,dx                      ; bytes to skip to the next row
        cld
.row:   mov  cx,dx
        rep  stosb
        add  di,bx
        dec  word [bp-14]
        jnz  .row
.done:  pop  es
        add  sp,2
        PLEAVE 10

; -----------------------------------------------------------------------------
;  draw_sprite(x, y, picture, flags)
;  Purpose : draw a 16-pixel wide picture; colour 0 is transparent. Clipped on
;            all four sides. flags: bit 0 = mirror left/right, bit 1 = 32 rows.
;  Inputs  : [bp+4]=x [bp+6]=y (top) [bp+8]=picture address [bp+10]=flags
;  Outputs : frame buffer          Changes : no register
;  Locals  : [bp-14] rows left, [bp-16] y of the current row
; -----------------------------------------------------------------------------
draw_sprite:
        PENTER
        sub  sp,4
        push es
        mov  es,[buf_seg]
        cld
        mov  si,[bp+8]
        mov  ax,16
        test word [bp+10],2
        jz   .set_rows
        mov  ax,32
.set_rows:
        mov  [bp-14],ax
        mov  ax,[bp+6]
        mov  [bp-16],ax
.row:
        mov  ax,[bp-16]
        cmp  ax,SCREEN_H                ; row above or below the screen
        jb   .row_visible
        add  si,16
        jmp  .next_row
.row_visible:
        mov  di,ax
        shl  di,8
        shl  ax,6
        add  di,ax
        add  di,[bp+4]                  ; di = offset of the first pixel
        mov  dx,[bp+4]                  ; dx = screen x of the pixel
        mov  cx,16
        test word [bp+10],1
        jnz  .mirrored
.plain:
        lodsb
        cmp  dx,SCREEN_W                ; off the left or right edge
        jae  .plain_skip
        or   al,al                      ; transparent
        jz   .plain_skip
        mov  [es:di],al
.plain_skip:
        inc  di
        inc  dx
        loop .plain
        jmp  .next_row
.mirrored:
        add  si,15                      ; read the row backwards
.back:
        mov  al,[si]
        dec  si
        cmp  dx,SCREEN_W
        jae  .back_skip
        or   al,al
        jz   .back_skip
        mov  [es:di],al
.back_skip:
        inc  di
        inc  dx
        loop .back
        add  si,17                      ; si now points at the next picture row
.next_row:
        inc  word [bp-16]
        dec  word [bp-14]
        jnz  .row
        pop  es
        add  sp,4
        PLEAVE 8

; -----------------------------------------------------------------------------
;  draw_tile(x, y, code)
;  Purpose : draw one 16x16 map tile. Solid tiles that are fully on screen are
;            copied with REP MOVSW; the others go through draw_sprite.
;  Inputs  : [bp+4]=x [bp+6]=y [bp+8]=tile code     Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
draw_tile:
        PENTER
        push es
        mov  bx,[bp+8]
        or   bx,bx                      ; sky: nothing to draw
        jz   .done
        shl  bx,1
        mov  si,[tile_art+bx]
        cmp  word [bp+8],9              ; codes 1..9 and 10 have no transparent pixel
        jbe  .opaque
        cmp  word [bp+8],T_STAIR
        jne  .see_through
.opaque:
        cmp  word [bp+4],SCREEN_W-16    ; partly off screen: use draw_sprite
        ja   .see_through
        mov  ax,[bp+6]
        mov  di,ax
        shl  di,8
        shl  ax,6
        add  di,ax
        add  di,[bp+4]
        mov  es,[buf_seg]
        mov  dx,16
        cld
.copy:  mov  cx,8
        rep  movsw
        add  di,SCREEN_W-16
        dec  dx
        jnz  .copy
        jmp  .done
.see_through:
        xor  ax,ax
        push ax                         ; flags
        push si                         ; picture
        push word [bp+6]
        push word [bp+4]
        call draw_sprite
.done:  pop  es
        PLEAVE 6

; -----------------------------------------------------------------------------
;  draw_map
;  Purpose : draw map rows 1..11. The first column is camera/16, drawn at screen
;            x = -(camera mod 16): 20 columns plus one partial column.
;  Inputs  : working_map, camera_x      Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
draw_map:
        PENTER
        sub  sp,2                       ; [bp-14] = screen x of the first column
        mov  ax,[camera_x]
        mov  dx,ax
        and  dx,15
        neg  dx
        mov  [bp-14],dx
        shr  ax,4                       ; first visible column
        mov  si,ax
        add  si,MAP_COLS                ; map row 1 (row 0 belongs to the HUD)
        mov  di,16                      ; screen y of row 1
.row:
        mov  bx,si
        mov  dx,[bp-14]
        mov  cx,21
.column:
        xor  ah,ah
        mov  al,[working_map+bx]
        push ax                         ; tile code
        push di                         ; y
        push dx                         ; x
        call draw_tile
        inc  bx
        add  dx,TILE
        cmp  dx,SCREEN_W
        jge  .next_row
        loop .column
.next_row:
        add  si,MAP_COLS
        add  di,TILE
        cmp  di,PLAY_H
        jb   .row
        add  sp,2
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_text(x, y, string, colour, scale)
;  Purpose : draw a zero-terminated string with the 5x7 bitmap font. Each font
;            pixel becomes a scale x scale square.
;  Inputs  : [bp+4]=x [bp+6]=y [bp+8]=string [bp+10]=colour [bp+12]=scale
;  Outputs : frame buffer          Changes : no register
;  Locals  : [bp-14] x of this character, [bp-16] font row, [bp-18] glyph
;            pointer, [bp-20] bits of the current font row
; -----------------------------------------------------------------------------
draw_text:
        PENTER
        sub  sp,8
        mov  ax,[bp+4]
        mov  [bp-14],ax
        mov  si,[bp+8]
.char:
        xor  ah,ah
        mov  al,[si]
        inc  si
        or   al,al
        jnz  .have_char
        jmp  .done
.have_char:
        sub  ax,32                      ; the font starts at the space character
        cmp  ax,58                      ; ... and ends at 'Z'
        jbe  .in_font
        jmp  .next_char
.in_font:
        mov  bx,ax
        shl  ax,3
        sub  ax,bx                      ; 7 bytes per glyph
        add  ax,font
        mov  [bp-18],ax
        mov  word [bp-16],0
.font_row:
        mov  bx,[bp-18]
        mov  al,[bx]
        mov  [bp-20],al
        inc  word [bp-18]
        xor  di,di                      ; di = column 0..4
.font_col:
        test byte [bp-20],10h           ; bit 4 = leftmost pixel
        jz   .no_pixel
        mov  ax,di
        mul  word [bp+12]
        add  ax,[bp-14]
        mov  bx,ax                      ; bx = pixel x
        mov  ax,[bp-16]
        mul  word [bp+12]
        add  ax,[bp+6]
        mov  cx,ax                      ; cx = pixel y
        push word [bp+10]
        cmp  word [bp+12],1
        jne  .square
        push cx
        push bx
        call put_pixel
        jmp  .no_pixel
.square:
        push word [bp+12]               ; height
        push word [bp+12]               ; width
        push cx
        push bx
        call fill_rect
.no_pixel:
        shl  byte [bp-20],1
        inc  di
        cmp  di,5
        jb   .font_col
        inc  word [bp-16]
        cmp  word [bp-16],7
        jb   .font_row
.next_char:
        mov  ax,6                       ; 5 pixels + 1 gap
        mul  word [bp+12]
        add  [bp-14],ax
        jmp  .char
.done:  add  sp,8
        PLEAVE 10

; -----------------------------------------------------------------------------
;  format_number(low, high, destination, digits)
;  Purpose : write a 32-bit number as zero-padded ASCII digits. Repeated
;            division by 10; the remainders are pushed on the stack and popped
;            again, so the most significant digit is written first.
;  Inputs  : [bp+4]=low word [bp+6]=high word [bp+8]=destination
;            [bp+10]=digit count          Outputs : the digit characters
;  Changes : no register
; -----------------------------------------------------------------------------
format_number:
        PENTER
        mov  bx,10
        mov  cx,[bp+10]
        mov  si,[bp+4]                  ; si = low word
        mov  ax,[bp+6]                  ; ax = high word
.divide:
        xor  dx,dx
        div  bx                         ; high / 10 : ax = new high, dx = carry
        xchg ax,si                      ; ax = low, si = new high
        div  bx                         ; (carry:low) / 10 : dx = this digit
        xchg ax,si                      ; si = new low, ax = new high
        push dx
        loop .divide
        mov  cx,[bp+10]
        mov  di,[bp+8]
.write: pop  dx
        add  dl,'0'
        mov  [di],dl
        inc  di
        loop .write
        PLEAVE 8

; -----------------------------------------------------------------------------
;  update_hud_text
;  Purpose : turn score, coins, clock and lives into the digit strings shown on
;            the HUD (Module 13).
;  Inputs  : score_lo/hi, coins, clock_secs, lives, bonus_pts, hp
;  Outputs : score_digits, coin_digits, time_digits, life_digits, bonus_digits
;  Changes : no register
; -----------------------------------------------------------------------------
update_hud_text:
        PENTER
        push word 6                     ; score: 6 digits
        push word score_digits
        push word [score_hi]
        push word [score_lo]
        call format_number
        push word 2                     ; coins: 2 digits
        push word coin_digits
        push word 0
        push word [coins]
        call format_number
        push word 3                     ; clock: 3 digits
        push word time_digits
        push word 0
        push word [clock_secs]
        call format_number
        push word 2
        push word life_digits
        push word 0
        push word [lives]
        call format_number
        push word 5                     ; time bonus: 5 digits
        push word bonus_digits
        push word 0
        push word [bonus_pts]
        call format_number
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_hud
;  Purpose : the fixed 16-pixel strip: yellow labels, white values, two hearts
;            (HP 1 = one filled + one empty, HP 2 = two filled), then the
;            black 8-pixel band at the bottom of the screen.
;  Inputs  : digit strings, hp, clock_secs      Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
draw_hud:
        PENTER
        FILL 0,0,320,16,C_BLACK
        FILL 0,PLAY_H,320,8,C_BLACK
        TEXT 8,1,lbl_score,C_YELLOW,1
        TEXT 88,1,lbl_coins,C_YELLOW,1
        TEXT 136,1,lbl_world,C_YELLOW,1
        TEXT 200,1,lbl_time,C_YELLOW,1
        TEXT 248,1,lbl_lives,C_YELLOW,1
        TEXT 284,1,lbl_health,C_YELLOW,1
        TEXT 8,9,score_digits,C_WHITE,1
        TEXT 88,9,coin_text,C_WHITE,1
        TEXT 136,9,world_text,C_WHITE,1
        mov  ax,C_WHITE                 ; hurry: the clock blinks red below 100
        cmp  word [clock_secs],100
        jae  .time_colour
        test word [frame_counter],8
        jz   .time_colour
        mov  ax,C_RED
.time_colour:
        push word 1
        push ax
        push word time_digits
        push word 9
        push word 200
        call draw_text
        TEXT 248,9,life_text,C_WHITE,1
        mov  ax,C_RED                   ; heart 1 is always filled
        push word 1
        push ax
        push word heart_full
        push word 9
        push word 284
        call draw_text
        mov  ax,C_RED                   ; heart 2 depends on the form
        mov  bx,heart_full
        cmp  byte [hp],2
        je   .second_heart
        mov  ax,C_RED
        mov  bx,heart_empty
.second_heart:
        push word 1
        push ax
        push bx
        push word 9
        push word 294
        call draw_text
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_panel(x, y, w, h)
;  Purpose : black box with a white border, used by the menu and end screens.
;  Inputs  : [bp+4]=x [bp+6]=y [bp+8]=width [bp+10]=height
;  Outputs : frame buffer          Changes : no register
; -----------------------------------------------------------------------------
draw_panel:
        PENTER
        push word C_WHITE
        push word [bp+10]
        push word [bp+8]
        push word [bp+6]
        push word [bp+4]
        call fill_rect
        mov  ax,[bp+4]
        add  ax,2
        mov  bx,[bp+6]
        add  bx,2
        mov  cx,[bp+8]
        sub  cx,4
        mov  dx,[bp+10]
        sub  dx,4
        push word C_BLACK
        push dx
        push cx
        push bx
        push ax
        call fill_rect
        PLEAVE 8

; -----------------------------------------------------------------------------
;  draw_clouds
;  Purpose : background clouds that scroll at half the camera speed (bonus).
;  Inputs  : camera_x, cloud_table      Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
draw_clouds:
        PENTER
        mov  si,cloud_table
        mov  cx,[camera_x]
        shr  cx,1                       ; half speed
.next:  mov  ax,[si]                    ; world x, 0FFFFh ends the list
        cmp  ax,0FFFFh
        je   .done
        sub  ax,cx
        mov  bx,[si+2]                  ; y
        add  si,4
        cmp  ax,SCREEN_W
        jge  .next
        cmp  ax,-40
        jle  .next
        push ax                         ; remember the cloud x
        mov  dx,ax
        add  dx,8
        FILL dx,bx,16,5,C_WHITE
        pop  ax
        push ax
        mov  dx,bx
        add  dx,5
        FILL ax,dx,32,6,C_WHITE
        pop  ax
        jmp  .next
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  flip_buffer
;  Purpose : copy the finished frame buffer to video memory (segment 0A000h)
;            with one REP MOVSW.
;  Inputs  : buf_seg      Outputs : the visible screen      Changes : no register
; -----------------------------------------------------------------------------
flip_buffer:
        PENTER
        push ds
        push es
        mov  ax,[buf_seg]
        mov  ds,ax
        mov  ax,0A000h
        mov  es,ax
        xor  si,si
        xor  di,di
        mov  cx,32000                   ; 64,000 bytes = 32,000 words
        cld
        rep  movsw
        pop  es
        pop  ds
        PLEAVE 0

; =============================================================================
;  MODULE 3 / 4 : map access, bodies and tile collision, scoring helpers
; =============================================================================

; -----------------------------------------------------------------------------
;  tile_offset(px, py)
;  Purpose : index of the map byte that covers the world pixel (px, py):
;            (py shr 4) * 60 + (px shr 4)   with  row*60 = row*64 - row*4
;  Inputs  : [bp+4] = px, [bp+6] = py
;  Outputs : AX = offset, or 0FFFFh when the pixel is outside the map
;  Changes : AX only
; -----------------------------------------------------------------------------
tile_offset:
        PENTERX
        mov  ax,[bp+6]
        cmp  ax,PLAY_H                  ; unsigned: also rejects negative rows
        jae  .outside
        mov  bx,[bp+4]
        cmp  bx,WORLD_W
        jae  .outside
        shr  ax,4                       ; row
        mov  cx,ax
        shl  ax,6                       ; row * 64
        shl  cx,2                       ; row * 4
        sub  ax,cx                      ; row * 60
        shr  bx,4                       ; column
        add  ax,bx
        jmp  .done
.outside:
        mov  ax,0FFFFh
.done:  PLEAVEX 4

; -----------------------------------------------------------------------------
;  get_tile(px, py)
;  Purpose : tile code at a world pixel. Left of / right of the level counts as
;            solid ground (invisible walls); above or below the map is sky.
;  Inputs  : [bp+4] = px, [bp+6] = py     Outputs : AX = tile code
;  Changes : AX only
; -----------------------------------------------------------------------------
get_tile:
        PENTERX
        push word [bp+6]
        push word [bp+4]
        call tile_offset
        cmp  ax,0FFFFh
        je   .outside
        mov  bx,ax
        xor  ah,ah
        mov  al,[working_map+bx]
        jmp  .done
.outside:
        mov  ax,1                       ; outside to the sides: wall
        cmp  word [bp+4],WORLD_W
        jae  .done
        xor  ax,ax                      ; above / below: open
.done:  PLEAVEX 4

; -----------------------------------------------------------------------------
;  body_hits_solid(body)
;  Purpose : does the hit box of a body overlap a solid tile (codes 1 to 10)?
;            Samples the left and right edge, and the top, bottom and middle
;            rows, so no tile can be skipped (boxes are at most 32 high).
;  Inputs  : [bp+4] = body record     Outputs : AX = 1 solid, 0 free
;  Changes : AX only
;  Locals  : [bp-12] left, [bp-14] right, [bp-16] bottom row, [bp-18] row now
; -----------------------------------------------------------------------------
body_hits_solid:
        PENTERX
        sub  sp,10
        mov  si,[bp+4]
        mov  ax,[si+B_X]
        mov  [bp-12],ax
        add  ax,[si+B_W]
        dec  ax
        mov  [bp-14],ax
        mov  ax,[si+B_Y]
        dec  ax
        mov  [bp-16],ax
        sub  ax,[si+B_H]
        inc  ax
        mov  [bp-18],ax                 ; first row = top of the box
.row:   mov  di,[bp-12]                 ; start at the left edge
.col:   push word [bp-18]
        push di
        call get_tile
        cmp  al,T_GROUND
        jb   .next_col
        cmp  al,T_STAIR
        jbe  .hit
.next_col:
        cmp  di,[bp-14]
        jge  .row_done
        add  di,TILE
        cmp  di,[bp-14]
        jle  .col
        mov  di,[bp-14]                 ; last sample exactly on the right edge
        jmp  .col
.row_done:
        mov  ax,[bp-18]
        cmp  ax,[bp-16]
        jge  .none
        add  ax,TILE
        cmp  ax,[bp-16]
        jle  .set_row
        mov  ax,[bp-16]
.set_row:
        mov  [bp-18],ax
        jmp  .row
.none:  xor  ax,ax
        jmp  .done
.hit:   mov  ax,1
.done:  add  sp,10
        PLEAVEX 2

; -----------------------------------------------------------------------------
;  move_body_x(body)
;  Purpose : move a body sideways by its 8.8 speed, one pixel at a time. The
;            fraction byte collects the sub-pixel part (carry = one more pixel).
;            A solid tile stops the body: B_WALL = 1 and the speed becomes 0.
;  Inputs  : [bp+4] = body record     Outputs : B_X, B_FX, B_VX, B_WALL
;  Changes : no register
; -----------------------------------------------------------------------------
move_body_x:
        PENTER
        mov  si,[bp+4]
        mov  byte [si+B_WALL],0
        mov  bx,[si+B_VX]
        mov  ax,bx
        sar  bx,8                       ; whole pixels (signed)
        add  [si+B_FX],al               ; fraction; carry = one extra pixel
        adc  bx,0
        or   bx,bx
        jz   .done
        jl   .left
.right: inc  word [si+B_X]
        push si
        call body_hits_solid
        or   ax,ax
        jz   .right_ok
        dec  word [si+B_X]
        jmp  .blocked
.right_ok:
        dec  bx
        jnz  .right
        jmp  .done
.left:  dec  word [si+B_X]
        push si
        call body_hits_solid
        or   ax,ax
        jz   .left_ok
        inc  word [si+B_X]
        jmp  .blocked
.left_ok:
        inc  bx
        jnz  .left
        jmp  .done
.blocked:
        mov  byte [si+B_WALL],1
        mov  word [si+B_VX],0
        mov  byte [si+B_FX],0
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  move_body_y(body)
;  Purpose : move a body up or down by its 8.8 speed, one pixel at a time.
;            Falling onto a solid tile sets B_GND = 1. Rising into one records
;            the map offset under the middle of the head in B_HEAD (0FFFFh if
;            nothing was hit). Both stop the vertical speed. A body that is
;            not rising also tests the pixel row below its feet, so a body that
;            stands still on the ground keeps B_GND = 1.
;  Inputs  : [bp+4] = body record     Outputs : B_Y, B_FY, B_VY, B_GND, B_HEAD
;  Changes : no register
; -----------------------------------------------------------------------------
move_body_y:
        PENTER
        mov  si,[bp+4]
        mov  byte [si+B_GND],0
        mov  word [si+B_HEAD],0FFFFh
        mov  bx,[si+B_VY]
        mov  ax,bx
        sar  bx,8
        add  [si+B_FY],al
        adc  bx,0
        or   bx,bx
        jz   .probe
        jl   .up
.down:  inc  word [si+B_Y]
        push si
        call body_hits_solid
        or   ax,ax
        jz   .down_ok
        dec  word [si+B_Y]
        mov  byte [si+B_GND],1
        jmp  .stop
.down_ok:
        dec  bx
        jnz  .down
        jmp  .probe
.up:    dec  word [si+B_Y]
        push si
        call body_hits_solid
        or   ax,ax
        jz   .up_ok
        inc  word [si+B_Y]
        mov  ax,[si+B_Y]                ; tile just above the head, middle column
        sub  ax,[si+B_H]
        dec  ax
        push ax
        mov  ax,[si+B_W]
        shr  ax,1
        add  ax,[si+B_X]
        push ax
        call tile_offset
        mov  [si+B_HEAD],ax
        jmp  .stop
.up_ok: inc  bx
        jnz  .up
        jmp  .done
.probe: cmp  word [si+B_VY],0
        jl   .done                      ; still rising
        inc  word [si+B_Y]              ; is there ground right under the feet?
        push si
        call body_hits_solid
        dec  word [si+B_Y]
        or   ax,ax
        jz   .done
        mov  byte [si+B_GND],1
.stop:  mov  word [si+B_VY],0
        mov  byte [si+B_FY],0
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  body_gravity(body)
;  Purpose : add gravity to the vertical speed, limited to the maximum fall speed.
;  Inputs  : [bp+4] = body record     Outputs : B_VY      Changes : no register
; -----------------------------------------------------------------------------
body_gravity:
        PENTER
        mov  si,[bp+4]
        mov  ax,[si+B_VY]
        add  ax,GRAVITY
        cmp  ax,FALL_MAX
        jle  .ok
        mov  ax,FALL_MAX
.ok:    mov  [si+B_VY],ax
        PLEAVE 2

; -----------------------------------------------------------------------------
;  bodies_overlap(a, b)
;  Purpose : rectangle overlap test of two hit boxes.
;  Inputs  : [bp+4] = body a, [bp+6] = body b
;  Outputs : AX = 1 overlap, 0 apart      Changes : AX only
; -----------------------------------------------------------------------------
bodies_overlap:
        PENTERX
        mov  si,[bp+4]
        mov  di,[bp+6]
        mov  ax,[si+B_X]                ; a.left  < b.right ?
        mov  bx,[di+B_X]
        add  bx,[di+B_W]
        cmp  ax,bx
        jge  .apart
        mov  ax,[di+B_X]                ; b.left  < a.right ?
        mov  bx,[si+B_X]
        add  bx,[si+B_W]
        cmp  ax,bx
        jge  .apart
        mov  ax,[si+B_Y]                ; a.bottom > b.top ?
        mov  bx,[di+B_Y]
        sub  bx,[di+B_H]
        cmp  ax,bx
        jle  .apart
        mov  ax,[di+B_Y]                ; b.bottom > a.top ?
        mov  bx,[si+B_Y]
        sub  bx,[si+B_H]
        cmp  ax,bx
        jle  .apart
        mov  ax,1
        jmp  .done
.apart: xor  ax,ax
.done:  PLEAVEX 4

; -----------------------------------------------------------------------------
;  init_body(body, x, y, w, h)
;  Purpose : clear a 22-byte body record and fill in its position and size.
;  Inputs  : [bp+4]=record [bp+6]=x [bp+8]=feet y [bp+10]=width [bp+12]=height
;  Outputs : the record      Changes : no register
; -----------------------------------------------------------------------------
init_body:
        PENTER
        push es
        push ds
        pop  es
        cld
        mov  di,[bp+4]
        mov  cx,B_SIZE/2
        xor  ax,ax
        rep  stosw
        mov  di,[bp+4]
        mov  ax,[bp+6]
        mov  [di+B_X],ax
        mov  ax,[bp+8]
        mov  [di+B_Y],ax
        mov  ax,[bp+10]
        mov  [di+B_W],ax
        mov  ax,[bp+12]
        mov  [di+B_H],ax
        mov  word [di+B_HEAD],0FFFFh
        pop  es
        PLEAVE 10

; =============================================================================
;  MODULE 5 : score, coins, lives
; =============================================================================

; -----------------------------------------------------------------------------
;  add_score(points)
;  Purpose : add to the 32-bit score with ADD / ADC and clamp it to 999,999.
;  Inputs  : [bp+4] = points (16 bit)     Outputs : score_lo, score_hi
;  Changes : no register
; -----------------------------------------------------------------------------
add_score:
        PENTER
        mov  ax,[bp+4]
        add  [score_lo],ax
        adc  word [score_hi],0
        cmp  word [score_hi],MAX_SCORE_HI
        jb   .ok
        ja   .clamp
        cmp  word [score_lo],MAX_SCORE_LO
        jbe  .ok
.clamp: mov  word [score_hi],MAX_SCORE_HI
        mov  word [score_lo],MAX_SCORE_LO
.ok:    PLEAVE 2

; -----------------------------------------------------------------------------
;  add_life
;  Purpose : one more life, never above 99.
;  Inputs  : lives     Outputs : lives     Changes : no register
; -----------------------------------------------------------------------------
add_life:
        cmp  word [lives],MAX_LIVES
        jae  .full
        inc  word [lives]
.full:  ret

; -----------------------------------------------------------------------------
;  add_coin
;  Purpose : coins + 1; the 100th coin gives a life and resets the counter.
;  Inputs  : coins     Outputs : coins, lives     Changes : no register
; -----------------------------------------------------------------------------
add_coin:
        inc  word [coins]
        cmp  word [coins],100
        jb   .done
        mov  word [coins],0
        call add_life
.done:  ret

; -----------------------------------------------------------------------------
;  award_stomp
;  Purpose : points of the next stomp in this jump, taken from the chain table
;            with the chain counter as index; after the 10th stomp a 1-UP.
;  Inputs  : stomp_chain, stomp_table     Outputs : score, stomp_chain + 1
;  Changes : no register
; -----------------------------------------------------------------------------
award_stomp:
        PENTER
        mov  bx,[stomp_chain]
        cmp  bx,10
        jae  .one_up
        shl  bx,1
        push word [stomp_table+bx]
        call add_score
        jmp  .count
.one_up:
        call add_life
.count: inc  word [stomp_chain]
        PLEAVE 0

; =============================================================================
;  MODULE 6 / 9 : Mario
; =============================================================================

; -----------------------------------------------------------------------------
;  reset_hero
;  Purpose : Small Mario at the start of the level.
;  Inputs  : none     Outputs : hero record, hp, face, invuln, stomp_chain
;  Changes : no register
; -----------------------------------------------------------------------------
reset_hero:
        PENTER
        push word 16
        push word 12
        push word GROUND_Y
        push word HERO_START_X
        push word hero
        call init_body
        mov  byte [hp],1
        mov  byte [face],0
        mov  word [invuln],0
        mov  word [stomp_chain],0
        mov  word [hero_prev_y],GROUND_Y
        PLEAVE 0

; -----------------------------------------------------------------------------
;  set_form(hp)
;  Purpose : switch between Small (1) and Super (2) Mario. The feet stay where
;            they are; only the box height changes (y_top = y_feet - height).
;  Inputs  : [bp+4] = new hp     Outputs : hp, hero height     Changes : none
; -----------------------------------------------------------------------------
set_form:
        PENTER
        mov  ax,[bp+4]
        mov  [hp],al
        mov  bx,16
        cmp  ax,2
        jne  .set
        mov  bx,32
.set:   mov  [hero+B_H],bx
        PLEAVE 2

; -----------------------------------------------------------------------------
;  kill_hero(hop)
;  Purpose : start the dying state (Section 5.8). hop = 1: Mario jumps up about
;            48 pixels first; hop = 0 (pit): he simply keeps falling.
;  Inputs  : [bp+4] = hop flag     Outputs : game_state, state_timer, hero speed
;  Changes : no register
; -----------------------------------------------------------------------------
kill_hero:
        PENTER
        mov  word [game_state],ST_DYING
        mov  word [state_timer],DEATH_FRAMES
        mov  word [hero+B_VX],0
        cmp  word [bp+4],0
        je   .done
        mov  word [hero+B_VY],DEATH_HOP
        mov  byte [hero+B_FY],0
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  hurt_hero
;  Purpose : an enemy touched Mario. Ignored while invulnerable. Super becomes
;            Small and blinks for 2 s; Small dies.
;  Inputs  : hp, invuln     Outputs : hp, invuln or the dying state
;  Changes : no register
; -----------------------------------------------------------------------------
hurt_hero:
        PENTER
        cmp  word [invuln],0
        jne  .done
        cmp  byte [hp],2
        jne  .die
        push word 1
        call set_form
        mov  word [invuln],INVULN_FRAMES
        jmp  .done
.die:   push word 1
        call kill_hero
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  update_hero   (frame step 3)
;  Purpose : read the keys, update speeds (walk, run, friction, braking, jump,
;            variable jump height, gravity), then move one axis at a time with
;            tile collision, trigger blocks hit from below, pick up map coins.
;  Inputs  : frame_keys, pressed, hero     Outputs : hero, blocks, score
;  Changes : no register
; -----------------------------------------------------------------------------
update_hero:
        PENTER
        mov  ax,[hero+B_Y]
        mov  [hero_prev_y],ax           ; feet position of the previous frame
        xor  bx,bx                      ; bx = +1 right, -1 left, 0 none
        cmp  byte [frame_keys+KEY_RIGHT],0
        je   .no_right
        inc  bx
.no_right:
        cmp  byte [frame_keys+KEY_LEFT],0
        je   .no_left
        dec  bx
.no_left:
        mov  dx,WALK_MAX
        cmp  byte [frame_keys+KEY_LSHIFT],0
        je   .have_limit
        mov  dx,RUN_MAX
.have_limit:
        mov  ax,[hero+B_VX]
        or   bx,bx
        jz   .friction
        jl   .go_left
        mov  byte [face],0              ; --- right
        mov  cx,WALK_ACCEL
        or   ax,ax
        jge  .right_accel
        add  cx,BRAKE_BONUS             ; pressing against the movement brakes faster
.right_accel:
        add  ax,cx
        cmp  ax,dx
        jle  .store_vx
        mov  ax,dx
        jmp  .store_vx
.go_left:
        mov  byte [face],1              ; --- left
        mov  cx,WALK_ACCEL
        or   ax,ax
        jle  .left_accel
        add  cx,BRAKE_BONUS
.left_accel:
        sub  ax,cx
        neg  dx
        cmp  ax,dx
        jge  .store_vx
        mov  ax,dx
        jmp  .store_vx
.friction:
        or   ax,ax
        jz   .store_vx
        jl   .friction_neg
        sub  ax,FRICTION
        jge  .store_vx
        xor  ax,ax
        jmp  .store_vx
.friction_neg:
        add  ax,FRICTION
        jle  .store_vx
        xor  ax,ax
.store_vx:
        mov  [hero+B_VX],ax

        mov  ax,[hero+B_VY]             ; --- vertical speed
        cmp  byte [hero+B_GND],0
        je   .airborne
        cmp  byte [pressed+KEY_SPACE],0 ; a new press starts a jump (no double jump)
        je   .gravity
        mov  ax,JUMP_SPEED
        mov  byte [hero+B_FY],0
        jmp  .gravity
.airborne:
        or   ax,ax
        jge  .gravity                   ; already falling
        cmp  byte [frame_keys+KEY_SPACE],0
        jne  .gravity                   ; Space still held: full jump
        cmp  ax,JUMP_CUTOFF
        jge  .gravity
        mov  ax,JUMP_CUTOFF             ; released early: cut the rise
.gravity:
        add  ax,GRAVITY
        cmp  ax,FALL_MAX
        jle  .vy_ok
        mov  ax,FALL_MAX
.vy_ok: mov  [hero+B_VY],ax

        push word hero                  ; --- move: x first, then y
        call move_body_x
        push word hero
        call move_body_y
        cmp  byte [hero+B_GND],0
        je   .in_air
        mov  word [stomp_chain],0       ; landing resets the stomp chain
.in_air:
        mov  ax,[hero+B_HEAD]
        cmp  ax,0FFFFh
        je   .no_head
        push ax
        call hit_block
.no_head:
        call collect_coins
        PLEAVE 0

; -----------------------------------------------------------------------------
;  hit_block(offset)
;  Purpose : Mario's head hit the tile at this map offset (Section 5.9).
;            Brick: breaks only for Super Mario (+50). "?" coin: becomes an empty
;            block, +200 and a coin. "?" mushroom: empty block, mushroom appears.
;  Inputs  : [bp+4] = map offset     Outputs : working_map, score, coins
;  Changes : no register
; -----------------------------------------------------------------------------
hit_block:
        PENTER
        mov  bx,[bp+4]
        mov  al,[working_map+bx]
        cmp  al,T_BRICK
        je   .brick
        cmp  al,T_Q_COIN
        je   .coin
        cmp  al,T_Q_MUSH
        je   .mushroom
        jmp  .done
.brick: cmp  byte [hp],2
        jne  .done                      ; Small Mario: the brick only bumps
        mov  byte [working_map+bx],T_SKY
        ADDPTS 50
        jmp  .done
.coin:  mov  byte [working_map+bx],T_EMPTY
        ADDPTS 200
        call add_coin
        push bx
        call start_pop
        jmp  .done
.mushroom:
        mov  byte [working_map+bx],T_EMPTY
        push bx
        call spawn_mushroom
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  start_pop(offset)
;  Purpose : start the little coin animation above a "?" block (bonus).
;  Inputs  : [bp+4] = map offset     Outputs : pops table     Changes : none
; -----------------------------------------------------------------------------
start_pop:
        PENTER
        mov  ax,[bp+4]
        xor  dx,dx
        mov  cx,MAP_COLS
        div  cx                         ; ax = row, dx = column
        mov  si,pops
        mov  cx,3
.find:  cmp  word [si+4],0
        je   .use
        add  si,6
        loop .find
        jmp  .done
.use:   shl  dx,4
        mov  [si],dx
        shl  ax,4
        sub  ax,TILE
        mov  [si+2],ax
        mov  word [si+4],POP_FRAMES
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  update_pops
;  Purpose : count down the coin pop-up timers.
;  Inputs  : pops     Outputs : pops     Changes : no register
; -----------------------------------------------------------------------------
update_pops:
        PENTER
        mov  si,pops
        mov  cx,3
.next:  cmp  word [si+4],0
        je   .skip
        dec  word [si+4]
.skip:  add  si,6
        loop .next
        PLEAVE 0

; -----------------------------------------------------------------------------
;  spawn_mushroom(offset)
;  Purpose : put a mushroom on top of the block at this map offset, in one of
;            the two free enemy slots (6 and 7). It starts moving right.
;  Inputs  : [bp+4] = map offset     Outputs : enemy slot     Changes : none
; -----------------------------------------------------------------------------
spawn_mushroom:
        PENTER
        mov  ax,[bp+4]
        xor  dx,dx
        mov  cx,MAP_COLS
        div  cx                         ; ax = row, dx = column
        mov  si,enemies+LEVEL_ENEMIES*B_SIZE
        mov  cx,ENEMY_SLOTS-LEVEL_ENEMIES
.find:  cmp  byte [si+B_STATE],E_OFF
        je   .use
        add  si,B_SIZE
        loop .find
        jmp  .done
.use:   shl  dx,4
        add  dx,2                       ; box is 12 wide, tile is 16
        shl  ax,4                       ; feet = top of the block
        push word 16
        push word 12
        push ax
        push dx
        push si
        call init_body
        mov  byte [si+B_KIND],K_MUSHROOM
        mov  byte [si+B_STATE],E_WALK
        mov  word [si+B_VX],MUSHROOM_SPEED
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  collect_coins
;  Purpose : every coin tile (code 11) inside Mario's box is collected:
;            tile becomes sky, +200, coins + 1.
;  Inputs  : hero, working_map     Outputs : map, score, coins
;  Changes : no register
;  Locals  : [bp-14] first column, [bp-16] last column, [bp-18] last row
; -----------------------------------------------------------------------------
collect_coins:
        PENTER
        sub  sp,6
        mov  ax,[hero+B_X]
        shr  ax,4
        mov  [bp-14],ax
        mov  ax,[hero+B_X]
        add  ax,[hero+B_W]
        dec  ax
        shr  ax,4
        mov  [bp-16],ax
        mov  ax,[hero+B_Y]
        dec  ax
        sar  ax,4
        mov  [bp-18],ax
        mov  si,[hero+B_Y]              ; first row
        sub  si,[hero+B_H]
        sar  si,4
        or   si,si
        jge  .row
        xor  si,si
.row:   mov  di,[bp-14]
.col:   mov  ax,si                      ; offset = row * 60 + column
        mov  bx,si
        shl  ax,6
        shl  bx,2
        sub  ax,bx
        add  ax,di
        mov  bx,ax
        cmp  bx,MAP_BYTES
        jae  .next_col
        cmp  byte [working_map+bx],T_COIN
        jne  .next_col
        mov  byte [working_map+bx],T_SKY
        ADDPTS 200
        call add_coin
.next_col:
        inc  di
        cmp  di,[bp-16]
        jle  .col
        inc  si
        cmp  si,[bp-18]
        jle  .row
        add  sp,6
        PLEAVE 0

; =============================================================================
;  MODULE 10 / 11 : enemies, shells and mushrooms
; =============================================================================

; -----------------------------------------------------------------------------
;  reset_enemies
;  Purpose : put the six level enemies back on their start squares (waiting to
;            be activated) and empty the two mushroom slots.
;  Inputs  : enemy_start     Outputs : enemies table     Changes : no register
; -----------------------------------------------------------------------------
reset_enemies:
        PENTER
        mov  di,enemies
        mov  bx,enemy_start
        mov  cx,LEVEL_ENEMIES
.next:  push word 16
        push word 12
        push word [bx+4]
        push word [bx+2]
        push di
        call init_body
        mov  ax,[bx]
        mov  [di+B_KIND],al
        mov  byte [di+B_STATE],E_WAIT
        add  bx,6
        add  di,B_SIZE
        loop .next
        mov  cx,ENEMY_SLOTS-LEVEL_ENEMIES
.empty: push word 16
        push word 12
        push word 0
        push word 0
        push di
        call init_body
        add  di,B_SIZE
        loop .empty
        PLEAVE 0

; -----------------------------------------------------------------------------
;  update_enemies   (frame step 4)
;  Purpose : walk through the enemy table with indexed addressing and update
;            every record.
;  Inputs  : enemies     Outputs : enemies     Changes : no register
; -----------------------------------------------------------------------------
update_enemies:
        PENTER
        mov  si,enemies
        mov  cx,ENEMY_SLOTS
.next:  push si
        call update_one_enemy
        add  si,B_SIZE
        loop .next
        PLEAVE 0

; -----------------------------------------------------------------------------
;  update_one_enemy(body)
;  Purpose : one record, by state: waiting (activate within one tile of the
;            screen), walking, flat Goomba (count down), still shell, sliding
;            shell. Bodies far to the left of the camera or below the map are
;            removed.
;  Inputs  : [bp+4] = body record     Outputs : the record     Changes : none
; -----------------------------------------------------------------------------
update_one_enemy:
        PENTER
        mov  si,[bp+4]
        mov  al,[si+B_STATE]
        or   al,al
        jz   .done
        cmp  al,E_WAIT
        je   .waiting
        cmp  al,E_FLAT
        je   .flat
        cmp  al,E_WALK
        je   .walk
        cmp  al,E_SHELL
        je   .shell
        push si
        call enemy_slide
        jmp  .check_gone
.walk:  push si
        call enemy_walk
        jmp  .check_gone
.shell: push si
        call body_gravity
        push si
        call move_body_y
        jmp  .check_gone
.flat:  dec  word [si+B_TIMER]
        jnz  .done
        mov  byte [si+B_STATE],E_OFF
        jmp  .done
.waiting:
        mov  ax,[si+B_X]
        sub  ax,[camera_x]
        cmp  ax,SCREEN_W+TILE
        jge  .done
        mov  byte [si+B_STATE],E_WALK
        mov  ax,GOOMBA_SPEED
        cmp  byte [si+B_KIND],K_KOOPA
        jne  .set_speed
        mov  ax,KOOPA_SPEED
.set_speed:
        neg  ax                         ; they walk towards Mario (left)
        mov  [si+B_VX],ax
        jmp  .done
.check_gone:
        mov  ax,[si+B_X]
        sub  ax,[camera_x]
        cmp  ax,-32
        jl   .gone
        cmp  word [si+B_Y],PLAY_H+48
        jl   .done
.gone:  mov  byte [si+B_STATE],E_OFF
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  enemy_walk(body)
;  Purpose : walking Goomba, Koopa or mushroom: gravity, move sideways, turn
;            around at walls, at other enemies and (Koopa only) at platform
;            edges, then move vertically.
;  Inputs  : [bp+4] = body record     Outputs : the record     Changes : none
; -----------------------------------------------------------------------------
enemy_walk:
        PENTER
        mov  si,[bp+4]
        mov  di,[si+B_VX]               ; remember the direction
        push si
        call body_gravity
        push si
        call move_body_x
        cmp  byte [si+B_WALL],0
        je   .no_wall
        neg  di                         ; wall: turn around
        mov  [si+B_VX],di
        jmp  .vertical
.no_wall:
        cmp  byte [si+B_KIND],K_MUSHROOM
        je   .vertical                  ; mushrooms ignore ledges and enemies
        cmp  byte [si+B_KIND],K_KOOPA
        jne  .others
        cmp  byte [si+B_GND],0
        je   .others
        mov  ax,[si+B_X]                ; Koopa: look at the ground ahead
        cmp  word [si+B_VX],0
        jl   .ahead_left
        add  ax,[si+B_W]
        jmp  .look
.ahead_left:
        dec  ax
.look:  push word [si+B_Y]
        push ax
        call get_tile
        cmp  al,T_GROUND
        jb   .edge
        cmp  al,T_STAIR
        jbe  .others
.edge:  neg  word [si+B_VX]
.others:
        mov  bx,enemies
        mov  cx,LEVEL_ENEMIES
.next:  cmp  bx,si
        je   .skip
        mov  al,[bx+B_STATE]
        cmp  al,E_WALK
        je   .check
        cmp  al,E_SHELL
        jne  .skip
.check: push bx
        push si
        call bodies_overlap
        or   ax,ax
        jz   .skip
        mov  ax,[bx+B_X]
        cmp  ax,[si+B_X]
        jl   .other_left
        cmp  word [si+B_VX],0           ; other one is on my right
        jle  .skip
        jmp  .flip
.other_left:
        cmp  word [si+B_VX],0           ; other one is on my left
        jge  .skip
.flip:  neg  word [si+B_VX]
.skip:  add  bx,B_SIZE
        loop .next
.vertical:
        push si
        call move_body_y
        PLEAVE 2

; -----------------------------------------------------------------------------
;  enemy_slide(body)
;  Purpose : sliding shell: gravity, move fast, bounce off walls, count down the
;            kick grace time, remove every Goomba / Koopa / still shell it
;            touches (+500 each).
;  Inputs  : [bp+4] = body record     Outputs : the record, score     Changes : none
; -----------------------------------------------------------------------------
enemy_slide:
        PENTER
        mov  si,[bp+4]
        mov  di,[si+B_VX]
        push si
        call body_gravity
        push si
        call move_body_x
        cmp  byte [si+B_WALL],0
        je   .moved
        neg  di                         ; bounce
        mov  [si+B_VX],di
.moved: push si
        call move_body_y
        cmp  word [si+B_TIMER],0
        je   .victims
        dec  word [si+B_TIMER]
.victims:
        mov  bx,enemies
        mov  cx,LEVEL_ENEMIES
.next:  cmp  bx,si
        je   .skip
        mov  al,[bx+B_STATE]
        cmp  al,E_WALK
        je   .victim
        cmp  al,E_SHELL
        jne  .skip
.victim:
        push bx
        push si
        call bodies_overlap
        or   ax,ax
        jz   .skip
        mov  byte [bx+B_STATE],E_OFF
        ADDPTS 500
.skip:  add  bx,B_SIZE
        loop .next
        PLEAVE 2

; -----------------------------------------------------------------------------
;  resolve_hits   (frame step 5)
;  Purpose : compare Mario with every record (stomp, damage, kick, mushroom).
;  Inputs  : hero, enemies     Outputs : score, hp, state     Changes : none
; -----------------------------------------------------------------------------
resolve_hits:
        PENTER
        mov  si,enemies
        mov  cx,ENEMY_SLOTS
.next:  push si
        call hero_vs_body
        cmp  word [game_state],ST_PLAYING
        jne  .done
        add  si,B_SIZE
        loop .next
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  hero_vs_body(body)
;  Purpose : the outcome table of Section 5.6 for one record.
;            Mushroom: +1000 and Small becomes Super. Still shell: kick (+400)
;            away from Mario. Walking enemy or sliding shell: stomp when Mario
;            falls and his feet were above the upper half of the enemy in the
;            previous frame (chain points, bounce); otherwise Mario is hurt.
;  Inputs  : [bp+4] = body record     Outputs : score, hp, speeds, state
;  Changes : no register
; -----------------------------------------------------------------------------
hero_vs_body:
        PENTER
        mov  si,[bp+4]
        mov  al,[si+B_STATE]
        cmp  al,E_WALK
        jb   .done                      ; off, or waiting
        cmp  al,E_FLAT
        je   .done
        cmp  al,E_WAIT
        je   .done
        push si
        push word hero
        call bodies_overlap
        or   ax,ax
        jz   .done
        cmp  byte [si+B_KIND],K_MUSHROOM
        jne  .not_mush
        push si
        call hero_get_mushroom
        jmp  .done
.not_mush:
        cmp  byte [si+B_STATE],E_SHELL
        jne  .not_shell
        push si
        call hero_kick_shell
        jmp  .done
.not_shell:
        cmp  byte [si+B_STATE],E_SLIDE
        jne  .contact
        cmp  word [si+B_TIMER],0        ; a freshly kicked shell ignores Mario
        jne  .done
.contact:
        push si
        call hero_contact_body
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  hero_get_mushroom(body)
;  Purpose : Mario touches a mushroom: +1000, mushroom gone, Small becomes Super.
;  Inputs  : [bp+4] = mushroom body     Outputs : score, hp, form
;  Changes : no register
; -----------------------------------------------------------------------------
hero_get_mushroom:
        PENTER
        mov  si,[bp+4]
        ADDPTS 1000
        mov  byte [si+B_STATE],E_OFF
        cmp  byte [hp],1
        jne  .done
        push word 2
        call set_form
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  hero_kick_shell(body)
;  Purpose : Mario touches a resting shell: +400 and the shell slides away.
;  Inputs  : [bp+4] = shell body        Outputs : score, shell state and speed
;  Changes : no register
; -----------------------------------------------------------------------------
hero_kick_shell:
        PENTER
        mov  si,[bp+4]
        ADDPTS 400
        mov  byte [si+B_STATE],E_SLIDE
        mov  word [si+B_TIMER],KICK_GRACE
        mov  ax,[hero+B_X]              ; slide away from Mario
        cmp  ax,[si+B_X]
        mov  ax,SHELL_SPEED
        jl   .slide_right
        neg  ax
.slide_right:
        mov  [si+B_VX],ax
        PLEAVE 2

; -----------------------------------------------------------------------------
;  hero_contact_body(body)
;  Purpose : Mario touches a walking enemy or sliding shell: stomp it when he
;            lands on it from above, otherwise Mario is hurt.
;  Inputs  : [bp+4] = enemy body        Outputs : score, enemy state, Mario
;  Changes : no register
; -----------------------------------------------------------------------------
hero_contact_body:
        PENTER
        mov  si,[bp+4]
        cmp  word [hero+B_VY],0         ; stomp test: moving down ...
        jle  .hurt
        mov  ax,[si+B_Y]                ; ... and the feet were above the upper half
        sub  ax,[si+B_H]
        add  ax,8
        cmp  ax,[hero_prev_y]
        jl   .hurt
        call award_stomp
        mov  word [si+B_VX],0
        cmp  byte [si+B_KIND],K_GOOMBA
        jne  .to_shell
        mov  byte [si+B_STATE],E_FLAT
        mov  word [si+B_TIMER],FLAT_FRAMES
        jmp  .bounce
.to_shell:
        mov  byte [si+B_STATE],E_SHELL
.bounce:
        mov  ax,STOMP_BOUNCE
        cmp  byte [frame_keys+KEY_SPACE],0
        je   .set_bounce
        mov  ax,STOMP_BOUNCE_HI         ; Space held: higher bounce
.set_bounce:
        mov  [hero+B_VY],ax
        mov  byte [hero+B_FY],0
        mov  ax,[si+B_Y]                ; stand on top of the defeated enemy
        sub  ax,[si+B_H]
        mov  [hero+B_Y],ax
        jmp  .done
.hurt:  call hurt_hero
.done:  PLEAVE 2

; -----------------------------------------------------------------------------
;  update_clock_and_timers   (frame step 6)
;  Purpose : add the timer ticks that passed since the last frame; every 30
;            ticks the level clock drops by one second. At 0 Mario dies. Also
;            counts the invulnerability timer down.
;  Inputs  : frame_ticks     Outputs : clock_secs, clock_ticks, invuln
;  Changes : no register
; -----------------------------------------------------------------------------
update_clock_and_timers:
        PENTER
        mov  ax,[frame_ticks]
        cmp  ax,4                       ; a long stall must not eat the clock
        jbe  .add
        mov  ax,4
.add:   add  [clock_ticks],ax
.second:
        cmp  word [clock_ticks],TICKS_PER_SEC
        jb   .timers
        sub  word [clock_ticks],TICKS_PER_SEC
        dec  word [clock_secs]
        jnz  .second
        push word 1                     ; time is up
        call kill_hero
        jmp  .done
.timers:
        cmp  word [invuln],0
        je   .done
        dec  word [invuln]
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  check_pit_and_flag   (frame step 7)
;  Purpose : Mario whose top has passed the bottom of the map dies (no hop).
;            Mario touching the flag pole starts the win sequence and scores by
;            the map row of his feet.
;  Inputs  : hero, pole_points     Outputs : game_state, score
;  Changes : no register
; -----------------------------------------------------------------------------
check_pit_and_flag:
        PENTER
        mov  ax,[hero+B_Y]
        sub  ax,[hero+B_H]
        cmp  ax,PLAY_H
        jl   .flag
        push word 0
        call kill_hero
        jmp  .done
.flag:  mov  ax,POLE_COL*TILE+10        ; pole strip: x = 6 .. 10 inside the column
        cmp  ax,[hero+B_X]
        jle  .done
        mov  ax,[hero+B_X]
        add  ax,[hero+B_W]
        cmp  ax,POLE_COL*TILE+6
        jle  .done
        mov  ax,[hero+B_Y]              ; pole covers y = 32 .. 143
        cmp  ax,32
        jle  .done
        sub  ax,[hero+B_H]
        cmp  ax,POLE_BASE_Y
        jge  .done
        mov  ax,[hero+B_Y]              ; row of the feet: (y-1) shr 4
        dec  ax
        sar  ax,4
        cmp  ax,9
        jbe  .row_ok
        mov  ax,9
.row_ok:
        mov  bx,ax
        shl  bx,1
        push word [pole_points+bx]
        call add_score
        mov  word [game_state],ST_WIN
        mov  word [win_phase],0
        mov  word [state_timer],WIN_FRAMES
        mov  word [hero+B_X],POLE_COL*TILE+2    ; snap to the pole
        mov  word [hero+B_VX],0
        mov  word [hero+B_VY],0
        mov  byte [hero+B_FY],0
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  update_camera   (frame step 8, rules of Section 5.3)
;  Purpose : the camera follows Mario once he is right of screen x = 160, never
;            moves back and stops at 640. Mario cannot leave through the left
;            screen edge or the right end of the level.
;  Inputs  : hero, camera_x     Outputs : camera_x, hero x and speed
;  Changes : no register
; -----------------------------------------------------------------------------
update_camera:
        PENTER
        mov  ax,[hero+B_X]
        sub  ax,[camera_x]
        cmp  ax,160
        jle  .limits
        mov  ax,[hero+B_X]
        sub  ax,160
        cmp  ax,CAMERA_MAX
        jle  .no_clip
        mov  ax,CAMERA_MAX
.no_clip:
        cmp  ax,[camera_x]
        jle  .limits                    ; never scroll back
        mov  [camera_x],ax
.limits:
        mov  ax,[hero+B_X]
        cmp  ax,[camera_x]
        jge  .right_end
        mov  ax,[camera_x]              ; invisible wall on the left
        mov  [hero+B_X],ax
        mov  word [hero+B_VX],0
.right_end:
        cmp  word [hero+B_X],HERO_MAX_X
        jle  .done
        mov  word [hero+B_X],HERO_MAX_X
        mov  word [hero+B_VX],0
.done:  PLEAVE 0

; =============================================================================
;  MODULE 12 : game start / restart
; =============================================================================

; -----------------------------------------------------------------------------
;  new_game
;  Purpose : everything back to the start: score 0, coins 0, 3 lives, then the
;            level itself (reset_level).
;  Inputs  : none     Outputs : score, coins, lives, level     Changes : none
; -----------------------------------------------------------------------------
new_game:
        PENTER
        mov  word [score_lo],0
        mov  word [score_hi],0
        mov  word [coins],0
        mov  word [lives],START_LIVES
        mov  word [bonus_pts],0
        call reset_level
        PLEAVE 0

; -----------------------------------------------------------------------------
;  reset_map
;  Purpose : copy the original map over the working map with one block move
;            (REP MOVSB), so broken bricks and used blocks come back.
;  Inputs  : original_map     Outputs : working_map     Changes : no register
; -----------------------------------------------------------------------------
reset_map:
        PENTER
        push es
        push ds
        pop  es
        cld
        mov  si,original_map
        mov  di,working_map
        mov  cx,MAP_BYTES
        rep  movsb
        pop  es
        PLEAVE 0

; -----------------------------------------------------------------------------
;  reset_level
;  Purpose : restore the map (reset_map), put Mario, the enemies, the mushroom
;            slots, the coin pop-ups and the camera at the start, clock to 300.
;            Score, coins and lives are not touched (kept after a lost life).
;  Inputs  : original_map     Outputs : working_map, hero, enemies, clock
;  Changes : no register
; -----------------------------------------------------------------------------
reset_level:
        PENTER
        call reset_map
        push es
        push ds
        pop  es
        cld
        mov  di,pops                    ; clear the coin pop-ups (3 x 3 words)
        mov  cx,9
        xor  ax,ax
        rep  stosw
        pop  es
        call reset_hero
        call reset_enemies
        mov  word [camera_x],0
        mov  word [clock_secs],LEVEL_TIME
        mov  word [clock_ticks],0
        mov  word [win_phase],0
        PLEAVE 0

; =============================================================================
;  MODULE 12 : the states (one handler per state, called through state_table)
; =============================================================================

; -----------------------------------------------------------------------------
;  state_title
;  Purpose : Up / Down move the highlight, Enter on START begins a new game,
;            Enter on EXIT or Esc leaves to DOS.
;  Inputs  : pressed[]     Outputs : menu_sel, game_state     Changes : none
; -----------------------------------------------------------------------------
state_title:
        PENTER
        cmp  byte [pressed+KEY_UP],0
        je   .no_up
        mov  word [menu_sel],0
.no_up: cmp  byte [pressed+KEY_DOWN],0
        je   .no_down
        mov  word [menu_sel],1
.no_down:
        cmp  byte [pressed+KEY_ESC],0
        je   .no_esc
        mov  word [game_state],ST_EXIT
        jmp  .done
.no_esc:
        cmp  byte [pressed+KEY_ENTER],0
        je   .done
        cmp  word [menu_sel],0
        jne  .exit_game
        call new_game
        mov  word [game_state],ST_PLAYING
        jmp  .done
.exit_game:
        mov  word [game_state],ST_EXIT
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_playing
;  Purpose : one frame of play, steps 3 to 8 of Section 5.13 in this order:
;            Mario, enemies, collisions, clock, death / flag checks, camera.
;            P pauses, Esc returns to the title, T and C are the debug keys.
;  Inputs  : pressed[], frame_keys[]     Outputs : the whole game state
;  Changes : no register
; -----------------------------------------------------------------------------
state_playing:
        PENTER
        cmp  byte [pressed+KEY_P],0
        je   .no_pause
        mov  word [game_state],ST_PAUSED
        jmp  .done
.no_pause:
        cmp  byte [pressed+KEY_ESC],0
        je   .no_esc
        mov  word [game_state],ST_TITLE
        mov  word [menu_sel],0
        jmp  .done
.no_esc:
        cmp  byte [pressed+KEY_T],0     ; debug: clock to 5 seconds
        je   .no_t
        mov  word [clock_secs],5
        mov  word [clock_ticks],0
.no_t:  cmp  byte [pressed+KEY_C],0     ; debug: 99 coins
        je   .no_c
        mov  word [coins],99
.no_c:  call update_hero
        call update_enemies
        call resolve_hits
        cmp  word [game_state],ST_PLAYING
        jne  .done
        call update_clock_and_timers
        cmp  word [game_state],ST_PLAYING
        jne  .done
        call check_pit_and_flag
        cmp  word [game_state],ST_PLAYING
        jne  .done
        call update_camera
        call update_pops
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_paused
;  Purpose : everything frozen; P resumes, Esc goes back to the title.
;  Inputs  : pressed[]     Outputs : game_state     Changes : no register
; -----------------------------------------------------------------------------
state_paused:
        PENTER
        cmp  byte [pressed+KEY_P],0
        je   .no_p
        mov  word [game_state],ST_PLAYING
        jmp  .done
.no_p:  cmp  byte [pressed+KEY_ESC],0
        je   .done
        mov  word [game_state],ST_TITLE
        mov  word [menu_sel],0
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_dying
;  Purpose : death animation of about 1.5 s: Mario falls with gravity and with
;            no collisions (he hopped up first unless he fell into a pit).
;            Afterwards lives - 1 and the Life-lost or the Game Over screen.
;  Inputs  : hero, state_timer     Outputs : hero, lives, game_state
;  Changes : no register
; -----------------------------------------------------------------------------
state_dying:
        PENTER
        mov  ax,[hero+B_VY]
        add  ax,GRAVITY
        cmp  ax,FALL_MAX
        jle  .speed_ok
        mov  ax,FALL_MAX
.speed_ok:
        mov  [hero+B_VY],ax
        mov  bx,ax
        sar  bx,8
        add  [hero+B_FY],al
        adc  bx,0
        add  [hero+B_Y],bx
        dec  word [state_timer]
        jnz  .done
        dec  word [lives]
        jz   .game_over
        mov  word [state_timer],LOST_FRAMES
        mov  word [game_state],ST_LIFE_LOST
        jmp  .done
.game_over:
        mov  word [game_state],ST_GAME_OVER
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_life_lost
;  Purpose : show the Life-lost screen for 2 s, then restart the level.
;  Inputs  : state_timer     Outputs : level reset, game_state     Changes : none
; -----------------------------------------------------------------------------
state_life_lost:
        PENTER
        dec  word [state_timer]
        jnz  .done
        call reset_level
        mov  word [game_state],ST_PLAYING
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_win
;  Purpose : win sequence after the flag: phase 0 slides down the pole at 3
;            pixels per frame, phase 1 walks right for 1 s. Then the time bonus
;            (seconds x 50) is added and the Level Complete screen starts.
;  Inputs  : win_phase, hero, clock_secs     Outputs : hero, score, game_state
;  Changes : no register
; -----------------------------------------------------------------------------
state_win:
        PENTER
        cmp  word [win_phase],0
        jne  .walk
        add  word [hero+B_Y],3
        cmp  word [hero+B_Y],POLE_BASE_Y
        jl   .done
        mov  word [hero+B_Y],POLE_BASE_Y
        mov  word [win_phase],1
        mov  word [state_timer],WIN_FRAMES
        mov  word [hero+B_VY],0
        mov  byte [hero+B_FY],0
        jmp  .done
.walk:  mov  byte [face],0
        add  word [hero+B_X],2
        push word hero
        call body_gravity
        push word hero
        call move_body_y
        dec  word [state_timer]
        jnz  .done
        mov  ax,[clock_secs]            ; time bonus = seconds left x 50
        mov  bx,50
        mul  bx
        mov  [bonus_pts],ax
        push ax
        call add_score
        mov  word [game_state],ST_COMPLETE
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_complete / state_game_over
;  Purpose : Enter returns to the title screen (the next game starts from zero).
;  Inputs  : pressed[]     Outputs : game_state     Changes : no register
; -----------------------------------------------------------------------------
state_complete:
state_game_over:
        PENTER
        cmp  byte [pressed+KEY_ENTER],0
        je   .done
        mov  word [game_state],ST_TITLE
        mov  word [menu_sel],0
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  state_exit
;  Purpose : placeholder for the EXIT state (the main loop leaves before it).
;  Inputs/Outputs : none     Changes : no register
; -----------------------------------------------------------------------------
state_exit:
        ret

; =============================================================================
;  MODULE 13 / 14 : drawing a frame (steps 9 and 10)
; =============================================================================

; -----------------------------------------------------------------------------
;  clear_buffer(fill)
;  Purpose : fill the whole frame buffer with one colour (REP STOSW).
;  Inputs  : [bp+4] = colour byte repeated in both halves of the word
;  Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
clear_buffer:
        PENTER
        push es
        mov  es,[buf_seg]
        xor  di,di
        mov  cx,32000
        mov  ax,[bp+4]
        cld
        rep  stosw
        pop  es
        PLEAVE 2

; -----------------------------------------------------------------------------
;  draw_frame
;  Purpose : build this frame in the buffer (depends on the state) and copy it
;            to the screen.
;  Inputs  : game_state     Outputs : the screen     Changes : no register
; -----------------------------------------------------------------------------
draw_frame:
        PENTER
        inc  word [frame_counter]
        call update_hud_text
        mov  bx,[game_state]
        shl  bx,1
        call word [draw_table+bx]
        call flip_buffer
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_scene
;  Purpose : the game picture: sky, clouds, tiles, coin pop-ups, enemies, Mario
;            and the HUD on top.
;  Inputs  : all game variables     Outputs : frame buffer     Changes : none
; -----------------------------------------------------------------------------
draw_scene:
        PENTER
        push word C_SKY*257
        call clear_buffer
        call draw_clouds
        call draw_map
        call draw_pops
        call draw_enemies
        call draw_hero
        call draw_hud
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_paused
;  Purpose : the frozen picture with a PAUSED box on top.
;  Inputs  : all game variables     Outputs : frame buffer     Changes : none
; -----------------------------------------------------------------------------
draw_paused:
        PENTER
        call draw_scene
        push word 52
        push word 120
        push word 76
        push word 100
        call draw_panel
        TEXT 124,84,str_paused,C_YELLOW,2
        TEXT 112,104,str_resume,C_WHITE,1
        TEXT 112,114,str_back,C_WHITE,1
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_hero
;  Purpose : Mario's sprite: standing, running (two frames) or jumping; mirrored
;            when he faces left; 16 or 32 rows high; blinking while invulnerable.
;            Dying and the win sequence use their own poses.
;  Inputs  : hero, hp, face, invuln     Outputs : frame buffer     Changes : none
; -----------------------------------------------------------------------------
draw_hero:
        PENTER
        cmp  word [invuln],0
        je   .visible
        test word [frame_counter],1     ; blink: skip every second frame
        jz   .done
.visible:
        xor  bx,bx                      ; pose 0 = stand
        cmp  word [game_state],ST_DYING
        je   .jump_pose
        cmp  word [game_state],ST_WIN
        jne  .normal
        cmp  word [win_phase],0
        je   .jump_pose                 ; hanging on the pole
        jmp  .walking
.normal:
        cmp  byte [hero+B_GND],0
        je   .jump_pose
        cmp  word [hero+B_VX],0
        je   .pose
.walking:
        test word [frame_counter],4     ; two running frames
        jz   .pose
        mov  bx,1
        jmp  .pose
.jump_pose:
        mov  bx,2
.pose:  mov  dx,16
        xor  di,di                      ; flags
        cmp  byte [hp],2
        jne  .pick
        add  bx,3
        mov  dx,32
        mov  di,2
.pick:  shl  bx,1
        mov  si,[hero_art+bx]
        cmp  byte [face],0
        je   .place
        or   di,1                       ; facing left: mirror
.place: mov  ax,[hero+B_X]
        sub  ax,[camera_x]
        sub  ax,2                       ; box is 12 wide, picture 16
        mov  bx,[hero+B_Y]
        sub  bx,dx
        SPRITE ax,bx,si,di
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_enemies
;  Purpose : draw every active record that is on screen: Goomba (two frames),
;            flat Goomba, Koopa (mirrored by direction), shell, mushroom.
;  Inputs  : enemies, camera_x     Outputs : frame buffer     Changes : none
; -----------------------------------------------------------------------------
draw_enemies:
        PENTER
        mov  si,enemies
        mov  cx,ENEMY_SLOTS
.next:  mov  al,[si+B_STATE]
        or   al,al
        jz   .skip
        cmp  al,E_WAIT
        je   .skip
        mov  ax,[si+B_X]
        sub  ax,[camera_x]
        sub  ax,2
        cmp  ax,SCREEN_W
        jge  .skip
        cmp  ax,-16
        jle  .skip
        mov  bx,[si+B_Y]
        sub  bx,16
        xor  dx,dx                      ; flags
        cmp  byte [si+B_KIND],K_MUSHROOM
        je   .mushroom
        cmp  byte [si+B_STATE],E_FLAT
        je   .flat
        cmp  byte [si+B_KIND],K_KOOPA
        je   .koopa
        mov  di,art_goomba_walk         ; Goomba: swap the mirror every 8 frames
        mov  dx,[frame_counter]
        shr  dx,3
        and  dx,1
        jmp  .draw
.flat:  mov  di,art_goomba_flat
        jmp  .draw
.mushroom:
        mov  di,art_mushroom
        jmp  .draw
.koopa: mov  di,art_shell
        cmp  byte [si+B_STATE],E_WALK
        jne  .draw
        mov  di,art_koopa_walk
        cmp  word [si+B_VX],0           ; the picture looks left: mirror when going right
        jle  .draw
        mov  dx,1
.draw:  SPRITE ax,bx,di,dx
.skip:  add  si,B_SIZE
        dec  cx
        jz   .done
        jmp  .next
.done:  PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_pops
;  Purpose : the coins that jump out of "?" blocks (bonus animation).
;  Inputs  : pops, camera_x     Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
draw_pops:
        PENTER
        mov  si,pops
        mov  cx,3
.next:  mov  dx,[si+4]
        or   dx,dx
        jz   .skip
        mov  ax,[si]
        sub  ax,[camera_x]
        mov  bx,POP_FRAMES
        sub  bx,dx
        shl  bx,1                       ; rises 2 pixels per frame
        mov  di,[si+2]
        sub  di,bx
        SPRITE ax,di,art_coin,0
.skip:  add  si,6
        dec  cx
        jnz  .next
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_tile_line(x, y, code, count, step_x, step_y)
;  Purpose : draw a row or a column of equal tiles (borders, ground).
;  Inputs  : [bp+4]=x [bp+6]=y [bp+8]=tile code [bp+10]=count
;            [bp+12]=x step [bp+14]=y step     Outputs : frame buffer
;  Changes : no register
; -----------------------------------------------------------------------------
draw_tile_line:
        PENTER
        mov  si,[bp+4]
        mov  di,[bp+6]
        mov  cx,[bp+10]
.next:  push word [bp+8]
        push di
        push si
        call draw_tile
        add  si,[bp+12]
        add  di,[bp+14]
        loop .next
        PLEAVE 12

; -----------------------------------------------------------------------------
;  draw_title
;  Purpose : the title screen: brick border, ground, clouds, the game name,
;            the menu with a highlight arrow and some artwork.
;  Inputs  : menu_sel     Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
draw_title:
        PENTER
        push word C_SKY*257
        call clear_buffer
        mov  word [camera_x],0
        call draw_clouds
        push word 0                     ; ground, two rows
        push word 16
        push word 20
        push word T_GROUND
        push word 160
        push word 0
        call draw_tile_line
        push word 0
        push word 16
        push word 20
        push word T_GROUND
        push word 176
        push word 0
        call draw_tile_line
        push word 0                     ; brick border: top, left, right
        push word 16
        push word 20
        push word T_BRICK
        push word 0
        push word 0
        call draw_tile_line
        push word 16
        push word 0
        push word 9
        push word T_BRICK
        push word 16
        push word 0
        call draw_tile_line
        push word 16
        push word 0
        push word 9
        push word T_BRICK
        push word 16
        push word 304
        call draw_tile_line
        push word 0                     ; little decoration
        push word 16
        push word 3
        push word T_BRICK
        push word 112
        push word 232
        call draw_tile_line
        push word 0
        push word 0
        push word 1
        push word T_Q_COIN
        push word 112
        push word 280
        call draw_tile_line
        push word 0                     ; pipe on the right
        push word 0
        push word 1
        push word 6
        push word 128
        push word 256
        call draw_tile_line
        push word 0
        push word 0
        push word 1
        push word 7
        push word 128
        push word 272
        call draw_tile_line
        push word 0
        push word 16
        push word 1
        push word 8
        push word 144
        push word 256
        call draw_tile_line
        push word 0
        push word 16
        push word 1
        push word 9
        push word 144
        push word 272
        call draw_tile_line
        SPRITE 40,144,art_small_stand,0
        SPRITE 80,144,art_goomba_walk,0
        SPRITE 200,144,art_koopa_walk,0
        SPRITE 176,144,art_mushroom,0
        TEXT 63,30,str_super,C_DBROWN,3
        TEXT 61,28,str_super,C_RED,3
        TEXT 96,62,str_engine,C_DBROWN,2
        TEXT 94,60,str_engine,C_YELLOW,2
        push word 46
        push word 144
        push word 80
        push word 88
        call draw_panel
        mov  ax,C_WHITE
        cmp  word [menu_sel],0
        jne  .start_plain
        mov  ax,C_YELLOW
        TEXT 94,86,str_arrow,C_YELLOW,2
.start_plain:
        TEXT 108,86,str_start,ax,2
        mov  ax,C_WHITE
        cmp  word [menu_sel],1
        jne  .exit_plain
        mov  ax,C_YELLOW
        TEXT 94,106,str_arrow,C_YELLOW,2
.exit_plain:
        TEXT 108,106,str_exit,ax,2
        TEXT 28,134,str_team,C_WHITE,1
        FILL 0,PLAY_H,320,8,C_BLACK
        TEXT 40,193,str_hint,C_LGRAY,1
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_life_lost
;  Purpose : black screen: world name, Mario icon and the lives that are left.
;  Inputs  : lives     Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
draw_life_lost:
        PENTER
        push word 0
        call clear_buffer
        TEXT 106,56,str_world,C_WHITE,2
        SPRITE 120,90,art_small_stand,0
        TEXT 146,94,life_text,C_WHITE,2
        TEXT 112,132,str_ready,C_YELLOW,1
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_complete
;  Purpose : Level Complete screen: coins, time left, bonus (time x 50) and the
;            final score.
;  Inputs  : coin_digits, time_digits, bonus_digits, score_digits
;  Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
draw_complete:
        PENTER
        push word 0
        call clear_buffer
        push word 144
        push word 240
        push word 24
        push word 40
        call draw_panel
        TEXT 76,36,str_complete,C_YELLOW,2
        TEXT 56,64,str_coins,C_WHITE,2
        TEXT 224,64,coin_digits,C_YELLOW,2
        TEXT 56,84,str_timeleft,C_WHITE,2
        TEXT 200,84,time_digits,C_YELLOW,2
        TEXT 56,104,str_bonus,C_WHITE,2
        TEXT 164,104,bonus_digits,C_YELLOW,2
        TEXT 56,124,str_final,C_WHITE,2
        TEXT 200,124,score_digits,C_YELLOW,2
        TEXT 97,152,str_enter,C_LGRAY,1
        PLEAVE 0

; -----------------------------------------------------------------------------
;  draw_game_over
;  Purpose : Game Over screen with the final score.
;  Inputs  : score_digits     Outputs : frame buffer     Changes : no register
; -----------------------------------------------------------------------------
draw_game_over:
        PENTER
        push word 0
        call clear_buffer
        push word 110
        push word 200
        push word 40
        push word 60
        call draw_panel
        TEXT 79,56,str_gameover,C_RED,3
        TEXT 94,96,str_final,C_WHITE,2
        TEXT 124,116,score_digits,C_YELLOW,2
        TEXT 97,138,str_enter,C_LGRAY,1
        PLEAVE 0

; =============================================================================
;  DATA : jump tables, constants tables, strings, font, level, pictures
; =============================================================================
state_table:
        dw state_title, state_playing, state_paused, state_dying, state_life_lost
        dw state_win, state_complete, state_game_over, state_exit
draw_table:
        dw draw_title, draw_scene, draw_paused, draw_scene, draw_life_lost
        dw draw_scene, draw_complete, draw_game_over, state_exit
hero_art:
        dw art_small_stand, art_small_run, art_small_jump
        dw art_super_stand, art_super_run, art_super_jump
tile_art:
        dw art_ground, art_ground, art_brick, art_qblock, art_qblock, art_empty
        dw art_pipe_tl, art_pipe_tr, art_pipe_bl, art_pipe_br, art_stair
        dw art_coin, art_pole, art_pole_top
stomp_table:                          ; points of stomp number 1 .. 10
        dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 5000, 8000
pole_points:                          ; by map row of Mario's feet, rows 0 .. 9
        dw 5000, 5000, 5000, 5000, 2000, 800, 400, 400, 100, 100
enemy_start:                          ; kind, x, feet y  (4 Goombas, 2 Koopas)
        dw 1, 208, 160
        dw 2, 336, 160
        dw 1, 568, 160
        dw 1, 600, 160
        dw 2, 720, 160
        dw 1, 770, 160
cloud_table:                          ; world x, y ; 0FFFFh ends the list
        dw 40,28, 180,22, 330,38, 520,26, 700,34, 880,24, 0FFFFh
palette_table:                        ; red, green, blue (6 bit each)
        db 0, 0, 0
        db 0, 0, 0
        db 63, 63, 63
        db 54, 10, 0
        db 8, 18, 54
        db 63, 47, 37
        db 44, 23, 5
        db 24, 12, 2
        db 0, 38, 0
        db 30, 56, 22
        db 63, 50, 6
        db 62, 38, 14
        db 50, 18, 6
        db 57, 44, 28
        db 29, 29, 29
        db 47, 47, 47
        db 0, 22, 0
        db 23, 37, 63
        db 15, 15, 15
art_pairs:                            ; picture letter, colour number
        db '.',0, 'K',1, 'W',2, 'R',3, 'B',4, 'S',5, 'N',6, 'D',7, 'G',8, 'g',9, 'Y',10, 'O',11, 'r',12, 'T',13, 'E',14, 'L',15, 'H',16, 0
map_pairs:                            ; level letter, tile code
        db '.',0, '#',1, 'B',2, '?',3, 'M',4, 'E',5, '[',6, ']',7, '{',8, '}',9, 'S',10, 'o',11, '|',12, 'F',13, 0
lbl_score: db 'SCORE', 0
lbl_coins: db 'COINS', 0
lbl_world: db 'WORLD', 0
lbl_time: db 'TIME', 0
lbl_lives: db 'LIVES', 0
lbl_health: db 'HEALTH', 0
heart_full: db '@', 0
heart_empty: db '<', 0
str_paused: db 'PAUSED', 0
str_resume: db 'P - RESUME', 0
str_back: db 'ESC - TITLE', 0
str_super: db 'SUPER MARIO', 0
str_engine: db 'E N G I N E', 0
str_arrow: db '>', 0
str_start: db 'START GAME', 0
str_exit: db 'EXIT', 0
str_team: db 'TEAM: MEMBER 1, MEMBER 2, MEMBER 3', 0
str_hint: db 'UP/DOWN: MOVE   ENTER: SELECT   ESC: EXIT', 0
str_world: db 'WORLD 1-1', 0
str_ready: db 'GET READY!', 0
str_complete: db 'LEVEL COMPLETE', 0
str_coins: db 'COINS', 0
str_timeleft: db 'TIME LEFT', 0
str_bonus: db 'BONUS', 0
str_final: db 'FINAL SCORE', 0
str_enter: db 'PRESS ENTER FOR TITLE', 0
str_gameover: db 'GAME OVER', 0
world_text: db '1-1', 0
msg_no_memory: db 'Not enough memory.', 13, 10, '$'
font:                                 ; 5x7 letters, 7 bytes per character, ' ' .. 'Z'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; ' '
        db 04h, 04h, 04h, 04h, 04h, 00h, 04h    ; '!'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '"'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '#'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '$'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '%'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '&'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '''
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '('
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; ')'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; '*'
        db 00h, 04h, 04h, 1Fh, 04h, 04h, 00h    ; '+'
        db 00h, 00h, 00h, 00h, 04h, 04h, 08h    ; ','
        db 00h, 00h, 00h, 1Fh, 00h, 00h, 00h    ; '-'
        db 00h, 00h, 00h, 00h, 00h, 0Ch, 0Ch    ; '.'
        db 01h, 01h, 02h, 04h, 08h, 10h, 10h    ; '/'
        db 0Eh, 11h, 13h, 15h, 19h, 11h, 0Eh    ; '0'
        db 04h, 0Ch, 04h, 04h, 04h, 04h, 0Eh    ; '1'
        db 0Eh, 11h, 01h, 02h, 04h, 08h, 1Fh    ; '2'
        db 0Eh, 11h, 01h, 06h, 01h, 11h, 0Eh    ; '3'
        db 02h, 06h, 0Ah, 12h, 1Fh, 02h, 02h    ; '4'
        db 1Fh, 10h, 1Eh, 01h, 01h, 11h, 0Eh    ; '5'
        db 06h, 08h, 10h, 1Eh, 11h, 11h, 0Eh    ; '6'
        db 1Fh, 01h, 02h, 04h, 08h, 08h, 08h    ; '7'
        db 0Eh, 11h, 11h, 0Eh, 11h, 11h, 0Eh    ; '8'
        db 0Eh, 11h, 11h, 0Fh, 01h, 02h, 0Ch    ; '9'
        db 00h, 04h, 04h, 00h, 04h, 04h, 00h    ; ':'
        db 00h, 00h, 00h, 00h, 00h, 00h, 00h    ; ';'
        db 0Ah, 15h, 11h, 11h, 0Ah, 04h, 00h    ; '<'
        db 00h, 00h, 1Fh, 00h, 1Fh, 00h, 00h    ; '='
        db 10h, 18h, 1Ch, 1Eh, 1Ch, 18h, 10h    ; '>'
        db 0Eh, 11h, 01h, 02h, 04h, 00h, 04h    ; '?'
        db 0Ah, 1Fh, 1Fh, 1Fh, 0Eh, 04h, 00h    ; '@'
        db 0Eh, 11h, 11h, 1Fh, 11h, 11h, 11h    ; 'A'
        db 1Eh, 11h, 11h, 1Eh, 11h, 11h, 1Eh    ; 'B'
        db 0Eh, 11h, 10h, 10h, 10h, 11h, 0Eh    ; 'C'
        db 1Eh, 11h, 11h, 11h, 11h, 11h, 1Eh    ; 'D'
        db 1Fh, 10h, 10h, 1Eh, 10h, 10h, 1Fh    ; 'E'
        db 1Fh, 10h, 10h, 1Eh, 10h, 10h, 10h    ; 'F'
        db 0Eh, 11h, 10h, 17h, 11h, 11h, 0Fh    ; 'G'
        db 11h, 11h, 11h, 1Fh, 11h, 11h, 11h    ; 'H'
        db 0Eh, 04h, 04h, 04h, 04h, 04h, 0Eh    ; 'I'
        db 07h, 02h, 02h, 02h, 02h, 12h, 0Ch    ; 'J'
        db 11h, 12h, 14h, 18h, 14h, 12h, 11h    ; 'K'
        db 10h, 10h, 10h, 10h, 10h, 10h, 1Fh    ; 'L'
        db 11h, 1Bh, 15h, 15h, 11h, 11h, 11h    ; 'M'
        db 11h, 19h, 15h, 13h, 11h, 11h, 11h    ; 'N'
        db 0Eh, 11h, 11h, 11h, 11h, 11h, 0Eh    ; 'O'
        db 1Eh, 11h, 11h, 1Eh, 10h, 10h, 10h    ; 'P'
        db 0Eh, 11h, 11h, 11h, 15h, 12h, 0Dh    ; 'Q'
        db 1Eh, 11h, 11h, 1Eh, 14h, 12h, 11h    ; 'R'
        db 0Fh, 10h, 10h, 0Eh, 01h, 01h, 1Eh    ; 'S'
        db 1Fh, 04h, 04h, 04h, 04h, 04h, 04h    ; 'T'
        db 11h, 11h, 11h, 11h, 11h, 11h, 0Eh    ; 'U'
        db 11h, 11h, 11h, 11h, 11h, 0Ah, 04h    ; 'V'
        db 11h, 11h, 11h, 15h, 15h, 1Bh, 11h    ; 'W'
        db 11h, 11h, 0Ah, 04h, 0Ah, 11h, 11h    ; 'X'
        db 11h, 11h, 0Ah, 04h, 04h, 04h, 04h    ; 'Y'
        db 1Fh, 01h, 02h, 04h, 08h, 10h, 1Fh    ; 'Z'
original_map:                         ; 60 columns x 12 rows, row 0 = HUD
        db '............................................................'
        db '............................................................'
        db '.......................................................F....'
        db '....................................ooo.....ooo........|....'
        db '.......................................................|....'
        db '.......................................................|....'
        db '......?BMB?........................BBBMB.oo.BB?BB....S.|....'
        db '........................ooo.....[]..................SS.|....'
        db '............ooo.[]..............{}.................SSS.|....'
        db '................{}..............{}................SSSS.S....'
        db '########################...##############..#################'
        db '########################...##############..#################'

art_begin:
art_ground:
    db 'gggggggggggggggg'
    db 'GGGGGGGGGGGGGGGG'
    db 'NNNNNNNNNNNNNNNN'
    db 'NNNNDNNNNNNNNNNN'
    db 'NNNNNNNNNNNNDNNN'
    db 'NNNNNNNNNNNNNNNN'
    db 'NNDNNNNNNNNNNNNN'
    db 'NNNNNNNNNNNNNNNN'
    db 'NNNNNNNNNNDNNNNN'
    db 'NNNNNNNNNNNNNNNN'
    db 'NNNNNNNDNNNNNNNN'
    db 'NDNNNNNNNNNNNNDN'
    db 'NNNNNNNNNNNNNNNN'
    db 'NNNNNDNNNNNNNNNN'
    db 'NNNNNNNNNNNDNNNN'
    db 'NNNNNNNNNNNNNNNN'
art_brick:
    db 'KKKKKKKKKKKKKKKK'
    db 'rrrrrrrKrrrrrrrK'
    db 'rrrrrrrKrrrrrrrK'
    db 'rrrrrrrKrrrrrrrK'
    db 'KKKKKKKKKKKKKKKK'
    db 'rrrKrrrrrrrKrrrr'
    db 'rrrKrrrrrrrKrrrr'
    db 'rrrKrrrrrrrKrrrr'
    db 'KKKKKKKKKKKKKKKK'
    db 'rrrrrrrKrrrrrrrK'
    db 'rrrrrrrKrrrrrrrK'
    db 'rrrrrrrKrrrrrrrK'
    db 'KKKKKKKKKKKKKKKK'
    db 'rrrKrrrrrrrKrrrr'
    db 'rrrKrrrrrrrKrrrr'
    db 'rrrKrrrrrrrKrrrr'
art_qblock:
    db 'KKKKKKKKKKKKKKKK'
    db 'KOOOOOOOOOOOOOOK'
    db 'KONOOOOOOOOOONOK'
    db 'KOOOOONNNNOOOOOK'
    db 'KOOOONNOOKNNOOOK'
    db 'KOOOONNOOONNDOOK'
    db 'KOOOOOOOOONNDOOK'
    db 'KOOOOOOOONNDOOOK'
    db 'KOOOOOOONNDOOOOK'
    db 'KOOOOOOONNDOOOOK'
    db 'KOOOOOOOOOOOOOOK'
    db 'KOOOOOOONNDOOOOK'
    db 'KOOOOOOONNDOOOOK'
    db 'KONOOOOOOOOOONOK'
    db 'KOOOOOOOOOOOOOOK'
    db 'KKKKKKKKKKKKKKKK'
art_empty:
    db 'KKKKKKKKKKKKKKKK'
    db 'KDNNNNNNNNNNNNDK'
    db 'KNKNNNNNNNNNNKNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNNNNNNNNNNNNNNK'
    db 'KNKNNNNNNNNNNKNK'
    db 'KDNNNNNNNNNNNNDK'
    db 'KKKKKKKKKKKKKKKK'
art_pipe_tl:
    db 'KKKKKKKKKKKKKKKK'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KgggGGGGGGGGGGGG'
    db 'KKKKKKKKKKKKKKKK'
art_pipe_tr:
    db 'KKKKKKKKKKKKKKKK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'GGGGGGGGGGGGHHGK'
    db 'KKKKKKKKKKKKKKKK'
art_pipe_bl:
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
    db '.KgggGGGGGGGGGGG'
art_pipe_br:
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
    db 'GGGGGGGGGGGHHGK.'
art_stair:
    db 'WWWWWWWWWWWWWWWE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WTTTTTTTTTTTTTEE'
    db 'WEEEEEEEEEEEEEEE'
    db 'EEEEEEEEEEEEEEEE'
art_coin:
    db '................'
    db '.....KKKKKK.....'
    db '....KYYYYYYK....'
    db '...KYYWYYYYYK...'
    db '...KYWYYYYYOK...'
    db '...KYWYYYYYOK...'
    db '...KYWYYYYYOK...'
    db '...KYWYYYYYOK...'
    db '...KYWYYYYYOK...'
    db '...KYWYYYYYOK...'
    db '...KYYYYYYYOK...'
    db '...KYYYYYYOOK...'
    db '....KYYYYOOK....'
    db '.....KKKKKK.....'
    db '................'
    db '................'
art_pole:
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
art_pole_top:
    db '......KggK......'
    db '.....KggggK.....'
    db '.....KggggK.....'
    db '......KggK......'
    db '.......Hg.......'
    db '...WWWWHg.......'
    db '..WWWGWHg.......'
    db '.WWGGGWHg.......'
    db '..WWWGWHg.......'
    db '...WWWWHg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
    db '.......Hg.......'
art_small_stand:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR......'
    db '...RRRBRRBRRR...'
    db '..RRRRBBBBRRRR..'
    db '..SSRBYBBYBRSS..'
    db '..SSSBBBBBBSSS..'
    db '..SSBBBBBBBBSS..'
    db '....BBB..BBB....'
    db '...DDDD..DDDD...'
art_small_run:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR......'
    db '...RRRBRRBRRR...'
    db '..RRRRBBBBRRRR..'
    db '..SSSBBBBBBBB...'
    db '.SSS.BBBBBBBB...'
    db '....BBBBBBBBB...'
    db '...BBB....BBB...'
    db '..DDD.....DDDD..'
art_small_jump:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR..SSS.'
    db '...RRRBRRBRRSSS.'
    db '..RRRRBBBBRRRSS.'
    db '..SSRBYBBYBR....'
    db '..SSSBBBBBBB....'
    db '...BBBBBBBBB....'
    db '..BBB....BBBDD..'
    db '..DD......DDDD..'
art_super_stand:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR......'
    db '....RRBRRR......'
    db '...RRRBRRBRRR...'
    db '...RRRBRRBRRR...'
    db '..RRRRBBBBRRRR..'
    db '..RRRRBBBBRRRR..'
    db '..SSRBYBBYBRSS..'
    db '..SSRBYBBYBRSS..'
    db '..SSSBBBBBBSSS..'
    db '..SSSBBBBBBSSS..'
    db '..SSBBBBBBBBSS..'
    db '..SSBBBBBBBBSS..'
    db '....BBB..BBB....'
    db '....BBB..BBB....'
    db '....BBB..BBB....'
    db '....BBB..BBB....'
    db '...DDDD..DDDD...'
    db '...DDDD..DDDD...'
    db '...DDDD..DDDD...'
    db '...DDDD..DDDD...'
    db '...DDDD..DDDD...'
art_super_run:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR......'
    db '....RRBRRR......'
    db '...RRRBRRBRRR...'
    db '...RRRBRRBRRR...'
    db '..RRRRBBBBRRRR..'
    db '..RRRRBBBBRRRR..'
    db '..SSSBBBBBBBB...'
    db '..SSSBBBBBBBB...'
    db '.SSS.BBBBBBBB...'
    db '.SSS.BBBBBBBB...'
    db '....BBBBBBBBB...'
    db '....BBBBBBBBB...'
    db '...BBB....BBB...'
    db '...BBB....BBB...'
    db '...BBB....BBB...'
    db '...BBB....BBB...'
    db '..DDD.....DDDD..'
    db '..DDD.....DDDD..'
    db '..DDD.....DDDD..'
    db '..DDD.....DDDD..'
    db '..DDD.....DDDD..'
art_super_jump:
    db '................'
    db '.....RRRRR......'
    db '....RRRRRRRRR...'
    db '....RRRRRRRRR...'
    db '....DDDSSDS.....'
    db '....DDDSSDS.....'
    db '...DSDSSSDSSS...'
    db '...DSDSSSDSSS...'
    db '...DSDDSSSDSSS..'
    db '...DDSSSSDDDD...'
    db '.....SSSSSSS....'
    db '....RRBRRR..SSS.'
    db '....RRBRRR..SSS.'
    db '...RRRBRRBRRSSS.'
    db '...RRRBRRBRRSSS.'
    db '..RRRRBBBBRRRSS.'
    db '..RRRRBBBBRRRSS.'
    db '..SSRBYBBYBR....'
    db '..SSRBYBBYBR....'
    db '..SSSBBBBBBB....'
    db '..SSSBBBBBBB....'
    db '...BBBBBBBBB....'
    db '...BBBBBBBBB....'
    db '..BBB....BBBDD..'
    db '..BBB....BBBDD..'
    db '..BBB....BBBDD..'
    db '..BBB....BBBDD..'
    db '..DD......DDDD..'
    db '..DD......DDDD..'
    db '..DD......DDDD..'
    db '..DD......DDDD..'
    db '..DD......DDDD..'
art_goomba_walk:
    db '................'
    db '......NNNN......'
    db '....NNNNNNNN....'
    db '...NNNNNNNNNN...'
    db '..NNNNNNNNNNNN..'
    db '.NWWNNNNNNNNWWN.'
    db '.NWKWNNNNNNWKWN.'
    db '.NWKWNNNNNNWKWN.'
    db '.NNNNNNNNNNNNNN.'
    db '..NNNNNNNNNNNN..'
    db '...NNNTTTTNNN...'
    db '....TTTTTTTT....'
    db '...TTTTTTTTTT...'
    db '...TTTTTTTTTT...'
    db '..KKKKK..KKKKK..'
    db '.KKKKKK..KKKKKK.'
art_goomba_flat:
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '..NNNNNNNNNNNN..'
    db '.NNWKNNNNNNKWNN.'
    db '.NNNNNNNNNNNNNN.'
    db '..TTTTTTTTTTTT..'
    db '.KKKKK....KKKKK.'
    db '................'
art_koopa_walk:
    db '................'
    db '...YYYY.........'
    db '..YYYYYY........'
    db '..YKYYYY........'
    db '..YYYYYY..GGGG..'
    db '...YYYY.GGggGGG.'
    db '...YYYYGGgGGgGG.'
    db '...YYYYGGGGGGGGG'
    db '...YYYYGGgGGgGGG'
    db '....YYYGGGGGGGG.'
    db '....YYYY.GGGGG..'
    db '....WWWWWWWWWW..'
    db '....YYY.YYY.....'
    db '....YYY.YYY.....'
    db '...NNNN.NNNN....'
    db '...NNNN.NNNN....'
art_shell:
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '.....GGGGGG.....'
    db '...GGGggGGGGG...'
    db '..GGggGGGGggGG..'
    db '.GGGGGGGGGGGGGG.'
    db '.GGggGGGGGGgGGG.'
    db '.WWWWWWWWWWWWWW.'
    db '..WWWWWWWWWWWW..'
    db '...TTTTTTTTTT...'
    db '....TTTTTTTT....'
    db '................'
art_mushroom:
    db '................'
    db '.....RRRRRR.....'
    db '...RRWWWRRRRR...'
    db '..RWWWWWRRRWWR..'
    db '.RRWWWWRRRRWWWR.'
    db '.RRRWWRRRRRRWWR.'
    db 'RRRRRRRRRRRRRRRR'
    db 'RWWRRRRRRRRRRWWR'
    db 'RWWRRRRWWRRRRRRR'
    db '.RRRRRRRRRRRRRR.'
    db '...WWWWWWWWWW...'
    db '...WWKWWWWKWW...'
    db '...WWKWWWWKWW...'
    db '....WWWWWWWW....'
    db '.....WWWWWW.....'
    db '................'

art_end:

; =============================================================================
;  VARIABLES (all start as zero; the strings hold the first HUD text)
; =============================================================================
; ---- video / timing
buf_seg: dw 0
tick_count: dw 0
last_tick: dw 0
frame_ticks: dw 0
bios_sum: dw 0
frame_counter: dw 0
saved_mode: db 0
old_int09: dw 0, 0
old_int08: dw 0, 0
skip_codes: db 0
; ---- keys: 128-byte tables, 1 = held / newly pressed
key_held: times 128 db 0
key_new: times 128 db 0
frame_keys: times 128 db 0
pressed: times 128 db 0
; ---- game state machine
game_state: dw 0
prev_state: dw 0
state_timer: dw 0
menu_sel: dw 0
win_phase: dw 0
; ---- hero data: body record, then on-ground is B_GND inside the record
hero: times 22 db 0
hp: db 1                              ; 1 = Small, 2 = Super
face: db 0                            ; 0 = right, 1 = left
invuln: dw 0
stomp_chain: dw 0
hero_prev_y: dw 0
camera_x: dw 0
; ---- enemies: 6 level enemies + 2 mushroom slots, 22 bytes each; coin pop-ups
enemies: times 176 db 0
pops: times 18 db 0
; ---- score, coins, lives, clock
score_lo: dw 0
score_hi: dw 0
coins: dw 0
lives: dw 0
clock_secs: dw 0
clock_ticks: dw 0
bonus_pts: dw 0
; ---- HUD text (digits are rewritten every frame)
score_digits: db '000000', 0
coin_text: db 'X'
coin_digits: db '00', 0
life_text: db 'X'
life_digits: db '03', 0
time_digits: db '300', 0
bonus_digits: db '00000', 0
; ---- work areas
lookup_table: times 256 db 0          ; letter -> number table used by convert_text
working_map: times 720 db 0           ; the level the player changes
        times 1024 db 0               ; the stack
stack_top:
program_end:
