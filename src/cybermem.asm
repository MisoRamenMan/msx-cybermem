; ===========================================================================
;  CYBERMEM.BIN  -  CYBERMEM: MSX のメモリを KB で見せて調べる (MSX2 以上 / SCREEN 7)
;
;  メモリの容量を「バンク数」ではなく KB でそのまま見せ、MEMTEST のような読み書きの確認もする。
;   - すべてのスロット・拡張スロットを調べ、RAM (メモリマッパー / 普通の RAM) を見つけて KB で表示
;   - 外側のリング = RAM (16KB ごとに 1 区画)、内側のリング = VRAM (16KB ごとに 1 区画)
;   - 右側にスロット別の容量と、スロット x ページのメモリマップ表
;   - SPACE でテスト: 55/AA, 00/FF, アドレスパターンの 3 回 (PASS 1-3)。中身は 256 バイトずつ
;     退避して書き戻すので、RAM ディスクや BASIC のプログラムも消えない
;   - C で配色 (紫 / シアン / アンバー)、ESC で BASIC に戻る
;
;  起動 (Disk BASIC / Nextor の BASIC):
;     CLEAR 200,&H87FF : BLOAD "CYBERMEM.BIN",R
;
;  メモリの使い方:
;     8800h-      このプログラムと変数 (ページ 2)
;     C400h-      琥珀のスキンと漢字の文字列 (ページ 3。テストではその場で退避して調べる)
;     C100h-C1FFh テスト中に 256 バイトを退避する場所 (ページ 3)
;     C200h-C3FFh 自前のスタック (ページ 3)
;  テストは割り込みを止めたまま (DI) 行う。テストする RAM の窓は
;     マッパー      : ページ 1 をそのスロットにし、ポート FDh でセグメントを選ぶ
;     普通の RAM    : ページ 0 / 1 を切り替える。ページ 2 / 3 は今使っている RAM だけ (その場で)
;  自分のコード・変数・スタックがあるところ (同じセグメント) はテストしない。
;  ページ 0 と 3 のスロット切り替えはページ 2 のコードで直接行う (ページ 3 を切り替えている間はスタックを使わない)。
; ===========================================================================

RDSLT       equ 000Ch
WRSLT       equ 0014h
ENASLT      equ 0024h
MSXVER      equ 002Dh
CGTABL      equ 0004h
CHGMOD      equ 005Fh
CHGET       equ 009Fh
CHPUT       equ 00A2h
KILBUF      equ 0156h
RAMAD2      equ 0F343h
RAMAD3      equ 0F344h
EXBRSA      equ 0FAF8h
MODE        equ 0FAFCh
HOKVLD      equ 0FB20h
DRVTBL      equ 0FB21h
SCRMOD      equ 0FCAFh
EXPTBL      equ 0FCC1h
SLTTBL      equ 0FCC5h
RG8SAV      equ 0FFE7h
RG9SAV      equ 0FFE8h
EXTBIO      equ 0FFCAh

BUF         equ 0C100h
STACK       equ 0C400h

VERSION     equ "1"         ; 画面の "V1.1"

; 色 (パレットは pal_base + 配色で変える)
C_BG        equ 1
C_GRID      equ 2
C_LINE      equ 3
C_ACC       equ 4
C_ACC2      equ 5
C_DIM       equ 6
C_WHITE     equ 7
C_WARN      equ 8
C_OK        equ 9
C_NG        equ 10
C_OFF       equ 11
C_ROT       equ 12          ; 12-15 = 回るリング (パレットを回す)

; リング
RCX         equ 178
RCY         equ 111
R_TICK      equ 158
R_TICKL     equ 150
R_TICKS     equ 154
R_YEL       equ 144
R_RAM_IN    equ 116
R_RAM_OUT   equ 132
R_VR_IN     equ 98
R_VR_OUT    equ 106
R_ROT_IN    equ 86
R_ROT_OUT   equ 90
R_THIN      equ 80

PX          equ 348         ; 右の欄
FOOT_Y      equ 198

; スロットの表 (1 つ 12 バイト)
S_ID        equ 0           ; スロット (bit7 = 拡張, bit3-2 = 拡張スロット, bit1-0 = 基本スロット)
S_KIND      equ 1           ; bit0 = RAM, bit1 = マッパー
S_PG        equ 2           ; +2..+5 ページ 0-3 の中身 (CLS_*)
S_SEGS      equ 6           ; マッパーのセグメント数 (0 = 256)
S_MASK      equ 7           ; 普通の RAM: RAM のあるページ (bit0-3)
S_KB        equ 8           ; RAM の KB (2 バイト)
SLOTSZ      equ 12
MAXSLOT     equ 16

CLS_EMPTY   equ 0
CLS_ROM     equ 1
CLS_RAM     equ 2
CLS_MAP     equ 3
CLS_BIOS    equ 4
CLS_BAS     equ 5
CLS_SUB     equ 6
CLS_DSK     equ 7
CLS_FM      equ 8

; テストの単位 (16KB ごと。1 つ 8 バイト)
U_KIND      equ 0           ; U_* (bit7 = そのリングの最後)
U_ID        equ 1           ; スロット
U_ARG       equ 2           ; セグメント / ページ / VRAM のブロック
U_EXCL      equ 3           ; テストしない所 (E_*)
U_STAT      equ 4           ; ST_*
U_DEV       equ 5           ; 右の欄の何行目か (VRAM = 0FFh)
U_S         equ 6           ; リングの何本目から (0-1023, 2 バイト)
UNITSZ      equ 8
MAXUNIT     equ 336         ; RAM 328 個 (5MB 強) + VRAM 8 個

U_MAP       equ 0           ; マッパーのセグメント (ページ 1 の窓)
U_P1        equ 1           ; 普通の RAM のページ 1
U_P2IN      equ 2           ; 今のページ 2 (その場で)
U_P3IN      equ 3           ; 今のページ 3 (その場で)
U_P0        equ 4           ; 普通の RAM のページ 0
U_SKIP      equ 5           ; 調べられない (よそのスロットのページ 2/3)
U_VRAM      equ 6

E_NONE      equ 0
E_CODE      equ 1           ; このプログラム (LOAD-var_end) のあるところ
E_P3        equ 2           ; C000h-C3FFh (退避場所・スタック)
E_P3X       equ 3           ; E_P3 + FF00h-FFFFh (拡張スロットの FFFFh はスロットの選択)
LOAD        equ 8800h       ; 読み込む番地 (CLEAR 200,&H87FF)
EX_LO       equ (LOAD - 8000h) >> 8
EX_HI       equ (var_end - 8000h + 255) >> 8

ST_NONE     equ 0
ST_OK       equ 1
ST_NG       equ 2
ST_RUN      equ 3
ST_SKIP     equ 4

MAXDEV      equ 6

        macro PAL p_r, p_g, p_b
        db (p_r) << 4 | (p_b), p_g
        endm
        macro FILLR f_x, f_y, f_w, f_h, f_c
        call fill_i
        dw f_x
        db f_y
        dw f_w
        db f_h, f_c
        endm
        macro TEXT t_x, t_y, t_c, t_s
        call text_i
        dw t_x
        db t_y, t_c
        db t_s, 0
        endm
        macro ARC a_s0, a_cnt, a_stp, a_c, a_ri, a_ro
        call arc_i
        dw a_s0, a_cnt
        db a_stp, a_c, a_ri, a_ro
        endm

; デバッグ版 (build.ps1 -Debug): 起動してから画面を切り替えるまでの段階と、調べているスロットを文字で出す
        macro DBG ch
        ifdef DEBUG
        push    af
        ld      a,ch
        call    dbg_put
        pop     af
        endif
        endm

        org     LOAD - 7
        ifdef DEBUG
        output  "build/debug/CYBERMEM.BIN"
        else
        output  "build/CYBERMEM.BIN"
        endif
        db      0FEh
        dw      LOAD
        dw      prog_end - 1
        dw      start

; ###########################################################################
start:
        ld      (save_sp),sp
        ld      sp,STACK
        ld      hl,var_start
        ld      de,var_start + 1
        ld      bc,var_end - var_start - 1
        ld      (hl),0
        ldir
        ld      a,(MODE)                ; VRAM が 128KB ないと SCREEN 7 にできない
        and     6
        cp      4
        jr      z,.vok
        ld      hl,s_novram
.pr:    ld      a,(hl)
        or      a
        jr      z,.pe
        call    CHPUT
        inc     hl
        jr      .pr
.pe:    ld      sp,(save_sp)
        ret
.vok:
        ld      a,(SCRMOD)
        ld      (orig_mode),a
        DBG 'I'
        call    sys_info
        call    kj_detect
        DBG 'M'
        call    get_mapsup
        DBG 'P'
        call    cur_p1slot
        DBG 'L'
        call    scan_slots
        DBG 'U'
        call    build_units
        ifdef DEBUG
        call    dbg_end
        endif
        ld      a,7
        call    CHGMOD
        di
        ld      a,(RG8SAV)
        or      02h                     ; スプライトを止める
        ld      b,a
        ld      c,8
        call    wrvdp
        ld      a,(RG9SAV)
        or      80h                     ; 212 ライン
        ld      b,a
        ld      c,9
        call    wrvdp
        ld      b,C_BG
        ld      c,7
        call    wrvdp
        xor     a
        ld      (theme),a
        call    apply_theme
        call    draw_all
        call    aq_init
        di
        call    key_state
        ld      (kprev),a

; ---------------------------------------------------------------------------
idle:
        call    wait_frame
        call    rotor_tick
        call    aq_tick
        di
        jp      c,quit
        call    read_keys
        bit     0,a
        jp      nz,quit
        bit     1,a
        jr      nz,.test
        bit     4,a
        jr      nz,.skin
        bit     2,a
        jr      z,idle
        ld      a,(theme)
        inc     a
        cp      3
        jr      c,.t
        xor     a
.t:     ld      (theme),a
        call    apply_theme
        jr      idle
.test:  call    run_test
        jr      idle
.skin:  ld      a,(kj_ok)               ; 漢字 ROM がなければ HUD だけ
        or      a
        jr      z,idle
        ld      a,(skin)
        inc     a
        cp      3
        jr      c,.s
        xor     a
.s:     ld      (skin),a
        call    apply_theme
        call    draw_all
        jr      idle

; ---------------------------------------------------------------------------
;  終了: キーを離すまで待って BASIC に戻る
quit:
.w:     call    key_state
        or      a
        jr      nz,.w
        call    vdp_wait
        ld      a,(RG8SAV)
        ld      b,a
        ld      c,8
        call    wrvdp
        ld      a,(orig_mode)
        call    CHGMOD
        di
        ld      hl,std_pal
        call    set_pal
        call    KILBUF
        ei
        ld      sp,(save_sp)
        ret

; ###########################################################################
;  本体の情報
sys_info:
        ld      a,(MSXVER)
        ld      (msxver),a
        di
        ld      a,1                     ; S#1 の VDP の ID (V9938 = 0, V9958 = 2)
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        in      a,(99h)
        ld      b,a
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ei
        ld      a,b
        rrca
        and     1Fh
        ld      (vdpid),a
        ld      hl,128                  ; MODE で 128KB を確かめてある
        ld      (vram_kb),hl
        ret

; 今のページ 1-3 のセグメント (MSX-DOS2 / Nextor のマッパー支援ルーチンがあればそれで、なければ BIOS の初期値)
get_mapsup:
        ld      a,2
        ld      (p1seg),a
        dec     a
        ld      (p2seg),a
        xor     a
        ld      (p3seg),a
        ld      a,(HOKVLD)
        rrca
        ret     nc
        ld      hl,0
        ld      de,0402h
        xor     a
        call    EXTBIO
        di
        ld      a,h
        or      l
        ret     z
        ld      (mapsup),hl
        ld      de,21h                  ; GET_P1
        add     hl,de
        call    call_hl
        ld      (p1seg),a
        ld      hl,(mapsup)
        ld      de,27h                  ; GET_P2
        add     hl,de
        call    call_hl
        ld      (p2seg),a
        ld      hl,(mapsup)
        ld      de,2Dh                  ; GET_P3
        add     hl,de
        call    call_hl
        ld      (p3seg),a
        di
        ret
call_hl:
        jp      (hl)

; ENASLT は IX / IY も壊すことがあるので守る
enaslt:
        push    ix
        push    iy
        call    ENASLT
        pop     iy
        pop     ix
        di                              ; BIOS が割り込みを許しても止めておく
        ret

; 今のページ 1 のスロット -> p1slot (テストのあと ENASLT で戻す)
cur_p1slot:
        in      a,(0A8h)
        rrca
        rrca
        and     3
        ld      e,a
        ld      d,0
        ld      hl,EXPTBL
        add     hl,de
        ld      a,(hl)
        and     80h
        jr      z,.n
        ld      hl,SLTTBL
        add     hl,de
        ld      a,(hl)
        and     0Ch
        or      80h
.n:     or      e
        ld      (p1slot),a
        ret

; ###########################################################################
;  スロットを調べる
scan_slots:
        ld      ix,slot_tab
        ld      c,0
.pl:    ld      hl,EXPTBL
        ld      b,0
        add     hl,bc
        ld      a,(hl)
        and     80h
        or      c
        ld      b,a                     ; B = スロット
.sl:    push    bc
        ld      a,b
        call    probe_slot
        pop     bc
        ld      de,SLOTSZ
        add     ix,de
        ld      hl,nslots
        inc     (hl)
        bit     7,b
        jr      z,.np
        ld      a,b
        add     a,4
        ld      b,a
        and     0Ch
        jr      nz,.sl
.np:    inc     c
        ld      a,c
        cp      4
        jr      c,.pl
        ret

; A = スロット, IX = 表の項目
probe_slot:
        ifdef DEBUG
        call    dbg_slot
        endif
        ld      (ix+S_ID),a
        ld      (cur_id),a
        ld      hl,EXPTBL               ; メイン ROM (BIOS / BASIC)
        cp      (hl)
        jr      nz,.p0a
        ld      (ix+S_PG+0),CLS_BIOS
        ld      (ix+S_PG+1),CLS_BAS
        jr      .p2
.p0a:   ld      hl,EXBRSA
        cp      (hl)
        jr      nz,.p0b
        ld      (ix+S_PG+0),CLS_SUB
        jr      .p1
.p0b:   ld      hl,0000h
        call    blank_chk
        jr      z,.p1
        ld      (ix+S_PG+0),CLS_ROM
.p1:    DBG 'b'
        ld      hl,4000h
        call    peek
        cp      'A'
        jr      nz,.p1n
        ld      hl,4001h
        call    peek
        cp      'B'
        jr      nz,.p1n
        ld      (ix+S_PG+1),CLS_ROM
        ld      hl,401Ch
        ld      de,s_opll
        call    peek_cmp4
        jr      nz,.p1d
        ld      (ix+S_PG+1),CLS_FM
        jr      .p2
.p1d:   call    in_drvtbl
        jr      nz,.p2
        ld      (ix+S_PG+1),CLS_DSK
        jr      .p2
.p1n:   ld      hl,4000h
        call    blank_chk
        jr      z,.p2
        ld      (ix+S_PG+1),CLS_ROM
.p2:    DBG 'c'
        ld      hl,8000h
        call    blank_chk
        jr      z,.p3
        ld      (ix+S_PG+2),CLS_ROM
.p3:    DBG 'd'
        ld      hl,0C000h
        call    blank_chk
        jr      z,.ram
        ld      (ix+S_PG+3),CLS_ROM
.ram:   DBG 'r'
        ; ページ 3 が RAM なら RAM のカートリッジ (マッパーなど)。ROM のカートリッジのページ 3 には
        ; バンク切り替えのレジスタがないので、書いて確かめても安全
        ld      a,(cur_id)
        ld      hl,RAMAD3
        cp      (hl)
        jr      z,.isram
        ld      hl,0C010h
        ld      c,1
        call    sa_run
        or      a
        ret     z
.isram: DBG 'm'
        ld      a,(cur_id)
        call    map_count
        cp      1
        jr      z,.plain
        ld      (ix+S_SEGS),a
        ld      (ix+S_KIND),3
        ld      l,a
        ld      h,0
        or      a
        jr      nz,.k
        inc     h
.k:     add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      (ix+S_KB),l
        ld      (ix+S_KB+1),h
        ld      a,CLS_MAP
        ld      (ix+S_PG+0),a
        ld      (ix+S_PG+1),a
        ld      (ix+S_PG+2),a
        ld      (ix+S_PG+3),a
        ret
.plain: DBG 'q'
        ld      (ix+S_KIND),1
        ld      e,08h                   ; ページ 3
        push    de
        ld      hl,0010h
        ld      c,1
        ld      a,(cur_id)
        call    sa_run
        pop     de
        or      a
        jr      z,.q1
        set     0,e
.q1:    DBG 'w'
        push    de
        ld      hl,4010h
        call    wr_test
        pop     de
        jr      nz,.q2
        set     1,e
.q2:    DBG 'x'
        ld      a,(cur_id)
        ld      hl,RAMAD2
        cp      (hl)
        jr      z,.q2y
        push    de
        ld      hl,8010h
        call    wr_test
        pop     de
        jr      nz,.q3
.q2y:   set     2,e
.q3:    ld      (ix+S_MASK),e
        ld      hl,0
        ld      b,4
        push    ix
.qc:    rr      e
        jr      nc,.qn
        ld      (ix+S_PG),CLS_RAM
        push    de
        ld      de,16
        add     hl,de
        pop     de
.qn:    inc     ix
        djnz    .qc
        pop     ix
        ld      (ix+S_KB),l
        ld      (ix+S_KB+1),h
        ret

; HL = アドレス -> A (スロット cur_id)。ページ 1/2 は RDSLT、ページ 0/3 は sa_run
peek:
        push    bc
        push    de
        ld      a,h
        cp      40h
        jr      c,.own
        cp      0C0h
        jr      nc,.own
        ld      a,(cur_id)
        call    RDSLT
        di
        jr      .x
.own:   ld      c,0
        ld      a,(cur_id)
        call    sa_run
.x:     pop     de
        pop     bc
        ret

; HL から 4 バイトが DE と同じなら Z
peek_cmp4:
        ld      b,4
.l:     push    bc
        push    de
        push    hl
        call    peek
        pop     hl
        pop     de
        pop     bc
        ex      de,hl
        cp      (hl)
        ex      de,hl
        ret     nz
        inc     hl
        inc     de
        djnz    .l
        ret

; HL = ページの先頭。8 か所読んで全部 FFh なら Z (何もない)
blank_chk:
        ld      b,8
        ld      c,0FFh
.l:     push    bc
        push    hl
        call    peek
        pop     hl
        pop     bc
        and     c
        ld      c,a
        ld      de,0801h
        add     hl,de
        djnz    .l
        ld      a,c
        cp      0FFh
        ret

; cur_id がディスクのインターフェイス (DRVTBL) なら Z
in_drvtbl:
        ld      hl,DRVTBL
        ld      b,4
.l:     ld      a,(hl)
        inc     hl
        or      a
        jr      z,.n
        ld      a,(cur_id)
        cp      (hl)
        ret     z
.n:     inc     hl
        djnz    .l
        or      1
        ret

; HL (ページ 1/2) が書けるか (RAM なら Z)。WRSLT で書いて読み返し、元に戻す
wr_test:
        push    hl
        call    peek
        pop     hl
        ld      (wt_v),a
        cpl
        ld      e,a
        ld      a,(cur_id)
        push    hl
        call    WRSLT
        di
        pop     hl
        push    hl
        call    peek
        pop     hl
        ld      b,a
        ld      a,(wt_v)
        cpl
        cp      b
        push    af
        ld      a,(wt_v)
        ld      e,a
        ld      a,(cur_id)
        call    WRSLT
        di
        pop     af
        ret

; A = スロットのマッパーのセグメント数 (0 = 256、1 = マッパーではない)
;  ページ 1 をそのスロットにして、各セグメントの先頭 1 バイトに番号を書いて読み返す (中身は msave に残して戻す。
;  鏡像になっても最後に元の値が残るよう、書くのは 255 から、戻すのは 0 から)
map_count:
        ld      h,40h
        call    enaslt
        di
        ld      hl,msave + 255
        ld      c,255
.w:     ld      a,c
        out     (0FDh),a
        ld      a,(4000h)
        ld      (hl),a
        dec     hl
        ld      a,c
        ld      (4000h),a
        dec     c
        ld      a,c
        cp      255
        jr      nz,.w
        ld      c,0
.r:     ld      a,c
        out     (0FDh),a
        ld      a,(4000h)
        cp      c
        jr      nz,.re
        inc     c
        jr      nz,.r
        ld      b,0                     ; 256 セグメント
        jr      .rs
.re:    ld      b,c
        ld      a,c
        or      a
        jr      nz,.rs
        inc     b                       ; ページ 1 が RAM でない -> マッパーではない扱い
.rs:    ld      hl,msave
        ld      c,0
.s:     ld      a,c
        out     (0FDh),a
        ld      a,(hl)
        ld      (4000h),a
        inc     hl
        inc     c
        jr      nz,.s
        ld      a,(p1seg)
        out     (0FDh),a
        push    bc
        ld      a,(p1slot)
        ld      h,40h
        call    enaslt
        pop     bc
        di
        ld      a,b
        ret

; ---------------------------------------------------------------------------
;  ページ 0 / 3 の 1 バイト: A = スロット, HL = アドレス, C = 0 読む / 1 RAM か (書いて確かめて戻す) -> A
sa_run:
        ld      (sa_hl),hl
        ld      b,a
        ld      a,c
        ld      (sa_op),a
        ld      a,h
        cp      0C0h
        jr      nc,sa_p3
        ld      a,b
        call    win0_open
        call    sa_access
        call    win0_close
        ld      a,(sa_val)
        ret

sa_access:
        ld      hl,(sa_hl)
        ld      a,(hl)
        ld      (sa_val),a
        ld      a,(sa_op)
        or      a
        ret     z
        ld      a,(sa_val)
        cpl
        ld      (hl),a
        ld      e,a
        ld      a,(hl)
        cp      e
        ld      a,(sa_val)
        ld      (hl),a
        ld      a,0
        jr      nz,.n
        inc     a
.n:     ld      (sa_val),a
        ret

; ページ 3: ここから戻すまでスタックを使わない
sa_p3:  di
        in      a,(0A8h)
        ld      (w0_a8),a
        ld      a,b
        and     3
        rrca
        rrca
        ld      d,a
        ld      a,(w0_a8)
        and     3Fh
        or      d
        out     (0A8h),a
        bit     7,b
        jr      z,.acc
        ld      a,(0FFFFh)
        cpl
        ld      (w0_sub),a
        and     3Fh
        ld      e,a
        ld      a,b
        rlca
        rlca
        rlca
        rlca
        and     0C0h
        or      e
        ld      (0FFFFh),a
.acc:   ld      hl,(sa_hl)
        ld      a,(hl)
        ld      (sa_val),a
        ld      a,(sa_op)
        or      a
        jr      z,.done
        ld      a,(sa_val)
        cpl
        ld      (hl),a
        ld      e,a
        ld      a,(hl)
        cp      e
        ld      a,(sa_val)
        ld      (hl),a
        ld      a,0
        jr      nz,.nr
        inc     a
.nr:    ld      (sa_val),a
.done:  bit     7,b
        jr      z,.r
        ld      a,(w0_sub)
        ld      (0FFFFh),a
.r:     ld      a,(w0_a8)
        out     (0A8h),a
        ld      a,(sa_val)
        ret

; ページ 0 をスロット A にする (DI のまま)。スタックはページ 3 なのでそのまま使える
win0_open:
        di
        ld      b,a
        in      a,(0A8h)
        ld      (w0_a8),a
        bit     7,b
        jr      z,.ne
        ld      a,b
        and     3
        ld      c,a
        rrca
        rrca
        ld      d,a
        ld      (w0_p6),a
        ld      a,(w0_a8)
        and     3Fh
        or      d
        out     (0A8h),a                ; ページ 3 = 基本スロット p (ここからスタックなし)
        ld      a,(0FFFFh)
        cpl
        ld      (w0_sub),a
        and     0FCh
        ld      e,a
        ld      a,b
        rrca
        rrca
        and     3
        or      e
        ld      (0FFFFh),a
        ld      a,(w0_a8)
        and     0FCh
        or      c
        out     (0A8h),a                ; ページ 3 を戻し、ページ 0 = p
        ld      a,1
        ld      (w0_exp),a
        ret
.ne:    xor     a
        ld      (w0_exp),a
        ld      a,b
        and     3
        ld      b,a
        ld      a,(w0_a8)
        and     0FCh
        or      b
        out     (0A8h),a
        ret

win0_close:
        ld      a,(w0_exp)
        or      a
        jr      z,.ne
        ld      a,(w0_a8)
        and     3Fh
        ld      b,a
        ld      a,(w0_p6)
        or      b
        out     (0A8h),a                ; ページ 3 = p (スタックなし)
        ld      a,(w0_sub)
        ld      (0FFFFh),a
.ne:    ld      a,(w0_a8)
        out     (0A8h),a
        ret

; ###########################################################################
;  右の欄の行 (dev_*) とテストの単位 (units) を作る
build_units:
        ld      ix,slot_tab
        ld      iy,units
        ld      a,(nslots)
        ld      b,a
.sl:    push    bc
        ld      a,(ix+S_KIND)
        and     1
        jp      z,.next
        ld      a,(ndev)
        cp      MAXDEV - 1              ; 最後の 1 行は VRAM
        jp      nc,.next
        ld      (cur_dev),a
        inc     a
        ld      (ndev),a
        ld      a,(cur_dev)
        ld      e,a
        ld      d,0
        ld      hl,dev_id
        add     hl,de
        ld      a,(ix+S_ID)
        ld      (hl),a
        ld      hl,dev_kb
        add     hl,de
        add     hl,de
        ld      a,(ix+S_KB)
        ld      (hl),a
        inc     hl
        ld      a,(ix+S_KB+1)
        ld      (hl),a
        ld      l,(ix+S_KB)
        ld      h,(ix+S_KB+1)
        ld      de,(total_kb)
        add     hl,de
        ld      (total_kb),hl
        ld      a,(ix+S_KIND)
        and     2
        jr      z,.plain
        ld      c,0
.ms:    call    unit_room
        jp      c,.next
        ld      (iy+U_KIND),U_MAP
        ld      a,(ix+S_ID)
        ld      (iy+U_ID),a
        ld      (iy+U_ARG),c
        ld      e,E_NONE
        ld      hl,RAMAD2
        cp      (hl)
        jr      nz,.m3
        ld      a,(p2seg)
        cp      c
        jr      nz,.m3
        ld      e,E_CODE
        jr      .me
.m3:    ld      a,(ix+S_ID)
        ld      hl,RAMAD3
        cp      (hl)
        jr      nz,.me
        ld      a,(p3seg)
        cp      c
        jr      nz,.me
        ld      e,E_P3
.me:    ld      (iy+U_EXCL),e
        ld      a,(cur_dev)
        ld      (iy+U_DEV),a
        call    unit_next
        inc     c
        ld      a,(ix+S_SEGS)
        cp      c
        jr      nz,.ms
        jr      .next
.plain: ld      c,0
.pp:    ld      a,(ix+S_MASK)
        ld      b,c
        inc     b
.sh:    rrca
        djnz    .sh
        jr      nc,.pn
        call    unit_room
        jr      c,.next
        ld      a,(ix+S_ID)
        ld      (iy+U_ID),a
        ld      (iy+U_ARG),c
        ld      a,(cur_dev)
        ld      (iy+U_DEV),a
        ld      (iy+U_EXCL),E_NONE
        ld      a,c
        or      a
        jr      nz,.p1x
        ld      (iy+U_KIND),U_P0
        jr      .pk
.p1x:   cp      1
        jr      nz,.p2x
        ld      (iy+U_KIND),U_P1
        jr      .pk
.p2x:   cp      2
        jr      nz,.p3x
        ld      (iy+U_KIND),U_SKIP
        ld      a,(ix+S_ID)
        ld      hl,RAMAD2
        cp      (hl)
        jr      nz,.pk
        ld      (iy+U_KIND),U_P2IN
        ld      (iy+U_EXCL),E_CODE
        jr      .pk
.p3x:   ld      (iy+U_KIND),U_SKIP
        ld      a,(ix+S_ID)
        ld      hl,RAMAD3
        cp      (hl)
        jr      nz,.pk
        ld      (iy+U_KIND),U_P3IN
        ld      e,E_P3
        bit     7,a
        jr      z,.p3e
        ld      e,E_P3X
.p3e:   ld      (iy+U_EXCL),e
.pk:    call    unit_next
.pn:    inc     c
        ld      a,c
        cp      4
        jr      c,.pp
.next:  ld      de,SLOTSZ
        add     ix,de
        pop     bc
        dec     b
        jp      nz,.sl
        ; RAM のリング
        ld      hl,(nunits)
        ld      (nram),hl
        ld      a,h
        or      l
        jr      z,.vr
        set     7,(iy+U_KIND-UNITSZ)
        ld      ix,units
        call    calc_spokes
.vr:    ; VRAM のリング (16KB x 8)
        ld      (vr_units),iy
        ld      c,0
.vl:    ld      (iy+U_KIND),U_VRAM
        ld      (iy+U_ARG),c
        ld      (iy+U_DEV),0FFh
        call    unit_next
        inc     c
        ld      a,c
        cp      8
        jr      c,.vl
        set     7,(iy+U_KIND-UNITSZ)
        ld      ix,(vr_units)
        ld      hl,8
        jp      calc_spokes

unit_room:
        ld      hl,(nunits)
        ld      de,MAXUNIT - 8
        or      a
        sbc     hl,de
        ccf
        ret

unit_next:
        ld      de,UNITSZ
        add     iy,de
        ld      hl,(nunits)
        inc     hl
        ld      (nunits),hl
        ret

; IX = 最初の単位, HL = 個数 -> 各単位の U_S (リングの 1024 本を等分)
calc_spokes:
        ld      (cs_n),hl
        ld      hl,1024
        ld      de,(cs_n)
        ld      bc,0
.d:     or      a
        sbc     hl,de
        jr      c,.dd
        inc     bc
        jr      .d
.dd:    add     hl,de
        ld      (cs_r),hl
        ld      (cs_q),bc
        ld      hl,0
        ld      (cs_s),hl
        ld      (cs_e),hl
        ld      bc,(cs_n)
.l:     ld      hl,(cs_s)
        ld      (ix+U_S),l
        ld      (ix+U_S+1),h
        ld      de,(cs_q)
        add     hl,de
        ld      (cs_s),hl
        ld      hl,(cs_e)
        ld      de,(cs_r)
        add     hl,de
        ld      de,(cs_n)
        or      a
        sbc     hl,de
        jr      c,.ne
        ld      (cs_e),hl
        ld      hl,(cs_s)
        inc     hl
        ld      (cs_s),hl
        jr      .nx
.ne:    add     hl,de
        ld      (cs_e),hl
.nx:    ld      de,UNITSZ
        add     ix,de
        dec     bc
        ld      a,b
        or      c
        jr      nz,.l
        ret

; ###########################################################################
;  テスト
run_test:
        ld      ix,units
        ld      bc,(nunits)
.c:     ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_SKIP
        ld      a,ST_NONE
        jr      nz,.c1
        ld      a,ST_SKIP
.c1:    ld      (ix+U_STAT),a
        ld      de,UNITSZ
        add     ix,de
        dec     bc
        ld      a,b
        or      c
        jr      nz,.c
        ld      hl,dev_err
        ld      b,MAXDEV
.ce:    ld      (hl),0
        inc     hl
        djnz    .ce
        ld      hl,0
        ld      (err_cnt),hl
        ld      (done),hl
        xor     a
        ld      (ferr_ok),a
        ld      (test_end),a
        inc     a
        ld      (ring_mode),a
        ld      hl,(nunits)             ; 全体 = 単位 x 3 回
        ld      d,h
        ld      e,l
        add     hl,hl
        add     hl,de
        ld      (total_u),hl
        call    draw_units
        ld      hl,s_scan
        ld      a,C_WARN
        call    status
        ld      hl,s_foot_test
        ld      a,C_WHITE
        call    footer
        ld      a,1
        ld      (pass),a
.pass:  ld      a,(pass)                ; 1: 55/AA  2: 00/FF  3: アドレス
        ld      hl,55AAh
        ld      b,0
        cp      1
        jr      z,.ps
        ld      hl,00FFh
        cp      2
        jr      z,.ps
        ld      hl,00FFh
        inc     b
.ps:    ld      a,h
        ld      (pat1),a
        ld      a,l
        ld      (pat2),a
        ld      a,b
        ld      (pat_kind),a
        call    center_pass
        ld      ix,units
        ld      bc,(nunits)
.u:     push    bc
        ld      (cur_unit),ix
        ld      a,(ix+U_STAT)
        cp      ST_SKIP
        jr      z,.un
        ld      (prev_st),a
        ld      (ix+U_STAT),ST_RUN
        call    unit_color
        call    draw_unit
        call    center_pct
        call    rotor_step
        call    test_unit
        ld      a,(prev_st)
        cp      ST_NG
        jr      z,.ng
        ld      a,(u_err)
        or      a
        ld      a,ST_OK
        jr      z,.st
.ng:    ld      a,(ix+U_DEV)            ; 右の欄に ERR
        cp      0FFh
        jr      z,.ngv
        ld      e,a
        ld      d,0
        ld      hl,dev_err
        add     hl,de
        ld      (hl),1
        jr      .ng2
.ngv:   ld      a,1
        ld      (vram_err),a
.ng2:   ld      a,ST_NG
.st:    ld      (ix+U_STAT),a
        call    unit_color
        call    draw_unit
.un:    ld      hl,(done)
        inc     hl
        ld      (done),hl
        call    read_keys
        and     09h                     ; ESC / STOP で中断
        jr      nz,.abort
        ld      de,UNITSZ
        add     ix,de
        pop     bc
        dec     bc
        ld      a,b
        or      c
        jr      nz,.u
        ld      a,(pass)
        inc     a
        ld      (pass),a
        cp      4
        jp      c,.pass
        ; 終わり: 100% を見せてから PASS / FAIL
        call    result_anim
        ld      a,1
        ld      (test_end),a
        call    center_idle
        call    draw_slots
        ld      hl,s_done
        ld      a,C_OK
        call    status
        ld      hl,(err_cnt)
        ld      a,h
        or      l
        jr      nz,.bad
        ld      hl,s_noerr
        ld      a,C_OK
        jp      footer
.bad:   call    fmt_err
        ld      hl,sbuf
        ld      a,C_NG
        jp      footer
.abort: pop     bc
        ld      a,(ypage)               ; ページ 1 を表示中なら戻す
        or      a
        call    nz,view_p0
        call    vr_clean
        call    center_idle
        call    draw_slots
        ld      hl,s_abort
        ld      a,C_WARN
        call    status
        ld      hl,s_foot
        ld      a,C_WHITE
        jp      footer

; IX = 単位をテストする -> (u_err) = 1 なら誤りあり
test_unit:
        xor     a
        ld      (u_err),a
        ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_MAP
        jr      z,.map
        cp      U_P1
        jr      z,.p1
        cp      U_P2IN
        jr      z,.p2
        cp      U_P3IN
        jr      z,.p3
        cp      U_P0
        jr      z,.p0
        cp      U_VRAM
        jp      z,vram_unit
        ret
.map:   ld      a,(ix+U_ID)
        ld      h,40h
        call    enaslt
        di
        ld      a,(ix+U_ARG)
        out     (0FDh),a
        ld      hl,4000h
        ld      a,(ix+U_EXCL)
        call    test_16k
        ld      a,(p1seg)
        out     (0FDh),a
.p1r:   ld      a,(p1slot)
        ld      h,40h
        call    enaslt
        di
        ret
.p1:    ld      a,(ix+U_ID)
        ld      h,40h
        call    enaslt
        di
        ld      hl,4000h
        xor     a
        call    test_16k
        jr      .p1r
.p2:    ld      hl,8000h
        ld      a,E_CODE
        jp      test_16k
.p3:    ld      hl,0C000h
        ld      a,(ix+U_EXCL)
        jp      test_16k
.p0:    ld      a,(ix+U_ID)
        call    win0_open
        ld      hl,0000h
        xor     a
        call    test_16k
        jp      win0_close

; HL = 窓の先頭 (16KB), A = E_* -> 256 バイトずつテスト
test_16k:
        ld      (t_base),hl
        ld      (t_excl),a
        xor     a
        ld      (t_ci),a
.l:     ld      a,(t_ci)
        ld      c,a
        ld      a,(t_excl)
        or      a
        jr      z,.go
        cp      E_CODE
        jr      nz,.e3
        ld      a,c
        cp      EX_LO
        jr      c,.go
        cp      EX_HI
        jr      c,.skip
        jr      .go
.e3:    ld      a,c
        cp      4
        jr      c,.skip
        ld      a,(t_excl)
        cp      E_P3X
        jr      nz,.go
        ld      a,c
        cp      63
        jr      z,.skip
.go:    ld      a,(t_base + 1)
        add     a,c
        ld      h,a
        ld      l,0
        call    test_chunk
.skip:  ld      hl,t_ci
        inc     (hl)
        ld      a,(hl)
        cp      64
        jr      c,.l
        ret

; HL = 256 バイトの先頭 (L = 0)。退避 -> (1) を全部書いて全部読む -> (2) を全部書いて全部読む -> 戻す
;  (2) は (1) の反転。ループは 16 回ずつ展開して速くしている
test_chunk:
        ld      (t_chunk),hl
        ld      de,BUF
        call    copy256
        ld      hl,(t_chunk)
        ld      a,(pat_kind)
        or      a
        jr      nz,.addr
        ld      a,(pat1)
        call    fv_const
        cpl
        call    fv_const
        jr      .rest
.addr:  ld      a,h
        call    fv_addr
        cpl
        call    fv_addr
.rest:  ld      hl,BUF
        ld      de,(t_chunk)
        ; そのまま copy256 へ

; HL -> DE に 256 バイト (LDI x 16 x 16)
copy256:
        ld      bc,256
.l:
        rept    16
        ldi
        endr
        jp      pe,.l
        ret

; A = 値。256 バイトに書いて、全部読んで確かめる (A はそのまま)
fv_const:
        ld      b,16
.f:
        rept    16
        ld      (hl),a
        inc     l
        endr
        djnz    .f
        ld      b,16
.v:
        rept    16
        cp      (hl)
        call    nz,rec_err
        inc     l
        endr
        dec     b
        jp      nz,.v
        ret

; A = H または その反転。値 = 位置 xor A (場所ごとに違う値)。A はそのまま
fv_addr:
        ld      d,a
        ld      b,16
.f:
        rept    16
        ld      a,l
        xor     d
        ld      (hl),a
        inc     l
        endr
        dec     b
        jp      nz,.f
        ld      b,16
.v:
        rept    16
        ld      a,l
        xor     d
        cp      (hl)
        call    nz,rec_err
        inc     l
        endr
        dec     b
        jp      nz,.v
        ld      a,d
        ret

; 誤り: A = 書いた値, (HL) = 読めた値
rec_err:
        push    af
        push    bc
        push    de
        push    hl
        ld      e,a
        ld      d,(hl)
        ld      bc,(t_base)
        or      a
        sbc     hl,bc
        call    rec_common
        pop     hl
        pop     de
        pop     bc
        pop     af
        ret

; E = 書いた値, D = 読めた値, HL = 単位の中の位置
rec_common:
        ld      a,1
        ld      (u_err),a
        push    hl
        ld      hl,(err_cnt)
        inc     hl
        ld      a,h
        or      l
        jr      z,.sat
        ld      (err_cnt),hl
.sat:   pop     hl
        ld      a,(ferr_ok)
        or      a
        ret     nz
        inc     a
        ld      (ferr_ok),a
        ld      (ferr_off),hl
        ld      a,e
        ld      (ferr_w),a
        ld      a,d
        ld      (ferr_r),a
        ld      hl,(cur_unit)
        ld      (ferr_unit),hl
        ret

; ---------------------------------------------------------------------------
;  VRAM の 16KB (IX+U_ARG = ブロック 0-7 = 64 ライン)
;  CPU からポート 98h で VRAM を読み書きすると、実機 (HB-F1XV) でテスト中に画面が一瞬 2 重に乱れた。
;  そこで VDP のコマンドだけで調べる: HMMV で 64 ラインを同じ値で塗り、SRCH で 1 ラインずつ
;  「その色ではない点」を探す (見つかったら POINT で 2 つの点を読んで記録)。
;  VRAM の中身は壊す (終わると BASIC が画面を作り直す)。表示中のページ 0 だけは、ブロック 0 の前に
;  ページ 1 へ写してそちらを表示・描画し (ypage = 1)、ブロック 3 のあとで写し戻す。
vram_unit:
        di
        call    vdp_wait
        ld      a,(ix+U_ARG)
        or      a
        call    z,view_p1
        ld      l,(ix+U_ARG)            ; 先頭のライン = ブロック x 64
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      (vr_y),hl
        ld      a,(pat_kind)
        or      a
        jr      nz,.addr
        ld      a,(pat1)
        call    vr_const
        ld      a,(pat2)
        call    vr_const
        jr      .end
.addr:  xor     a
        call    vr_lines
        ld      a,0FFh
        call    vr_lines
.end:   ld      a,(ix+U_ARG)
        cp      7
        jp      z,vr_clean              ; 最後のブロックのあと: 画面の外を 0 に戻す
        cp      3
        ret     nz
        jp      view_p0

; 画面の外 (ページ 0 のライン 212-255 とページ 1) を 0 で塗り、テスト前と同じ状態に戻す
;  (テストの模様が残ったままだと、実機で終わったあとに画面が揺れた)
vr_clean:
        xor     a
        ld      (vr_val),a
        ld      hl,212
        ld      b,44
        call    vr_hmmv
        ld      hl,256
        ld      b,128
        call    vr_hmmv
        ld      hl,384
        ld      b,128
        jp      vr_hmmv

; A = 値 (55/AA/00/FF)。64 ラインをまとめて塗ってから 1 ラインずつ調べる
vr_const:
        ld      (vr_val),a
        ld      hl,(vr_y)
        ld      b,64
        call    vr_hmmv
        xor     a
        ld      (t_ci),a
.l:     call    vr_check
        ld      hl,t_ci
        inc     (hl)
        ld      a,(hl)
        cp      64
        jr      c,.l
        ret

; A = 0 / FFh。ライン n を色 (n xor A) で塗って調べる (ラインごとに違う値)
vr_lines:
        ld      (va_m),a
        xor     a
        ld      (t_ci),a
.l:     ld      a,(va_m)
        ld      c,a
        ld      a,(t_ci)
        xor     c
        and     0Fh
        ld      c,a
        rlca
        rlca
        rlca
        rlca
        or      c
        ld      (vr_val),a
        call    vr_cury
        ld      b,1
        call    vr_hmmv
        call    vr_check
        ld      hl,t_ci
        inc     (hl)
        ld      a,(hl)
        cp      64
        jr      c,.l
        ret

; HMMV: (0, HL) から 512 x B ドットを (vr_val) で塗る
vr_hmmv:
        push    bc
        push    hl
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        pop     hl
        pop     de
        xor     a
        out     (c),a                   ; DX = 0
        out     (c),a
        out     (c),l                   ; DY
        out     (c),h
        out     (c),a                   ; NX = 512
        ld      a,2
        out     (c),a
        out     (c),d                   ; NY
        xor     a
        out     (c),a
        ld      a,(vr_val)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,0C0h                  ; HMMV
        out     (c),a
        jp      vdp_wait

; ライン (vr_y + t_ci) に (vr_val) と違う色の点がないか SRCH で探す
vr_check:
        ld      hl,0
        ld      (vr_sx),hl
.s:     call    vdp_wait
        ld      a,32
        call    vdp_regs
        ld      hl,(vr_sx)
        out     (c),l
        out     (c),h
        call    vr_cury
        out     (c),l
        out     (c),h
        ld      a,44
        call    vdp_regs
        ld      a,(vr_val)
        and     0Fh
        out     (c),a                   ; この色を
        ld      a,2                     ; EQ = 1: この色でない点を右へ探す
        out     (c),a
        ld      a,60h                   ; SRCH
        out     (c),a
        call    vdp_wait
        ld      a,2
        call    rd_stat
        and     10h                     ; BD: 見つけた
        ret     z
        ld      a,8
        call    rd_stat
        ld      l,a
        ld      a,9
        call    rd_stat
        and     1
        ld      h,a
        ld      (vr_fx),hl
        res     0,l                     ; そのバイトの 2 つの点を読む
        call    vr_point
        rlca
        rlca
        rlca
        rlca
        ld      (vr_tmp),a
        ld      hl,(vr_fx)
        set     0,l
        call    vr_point
        ld      hl,vr_tmp
        or      (hl)
        ld      d,a                     ; D = 読めた値
        ld      a,(vr_val)
        ld      e,a                     ; E = 書いた値
        ld      hl,(vr_fx)
        srl     h
        rr      l                       ; L = バイトの位置
        ld      a,(t_ci)
        ld      h,a                     ; H = ブロック内のライン
        call    rec_common
        ld      hl,(vr_fx)              ; 次のバイトから探し直す
        set     0,l
        inc     hl
        ld      (vr_sx),hl
        ld      a,h
        cp      2
        jr      c,.s
        ret

; POINT: 点 (HL, vr_y + t_ci) の色 -> A
vr_point:
        push    hl
        call    vdp_wait
        ld      a,32
        call    vdp_regs
        pop     hl
        out     (c),l
        out     (c),h
        call    vr_cury
        out     (c),l
        out     (c),h
        ld      a,45
        call    vdp_regs
        xor     a
        out     (c),a
        ld      a,40h                   ; POINT
        out     (c),a
        call    vdp_wait
        ld      a,7
        jp      rd_stat

; HL = vr_y + t_ci (BC はそのまま)
vr_cury:
        ld      hl,(vr_y)
        ld      a,(t_ci)
        add     a,l
        ld      l,a
        ret     nc
        inc     h
        ret

; A = 番号。ステータスレジスタ S#n を読む -> A (R#15 は 0 に戻す)
rd_stat:
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        in      a,(99h)
        push    af
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        pop     af
        ret

; ページ 0 の画面をページ 1 に写して、表示も描画もページ 1 に
view_p1:
        ld      hl,hmmm_01
        call    vr_hmmm
        ld      a,1
        ld      (ypage),a
        ld      bc,3F02h
        jp      wrvdp

; ページ 1 の画面をページ 0 に写し戻して、表示も描画もページ 0 に
view_p0:
        ld      hl,hmmm_10
        call    vr_hmmm
        xor     a
        ld      (ypage),a
        ld      bc,1F02h
        jp      wrvdp

; HL = HMMM のレジスタ 32-46 の値
vr_hmmm:
        push    hl
        call    vdp_wait
        ld      a,32
        call    vdp_regs
        pop     hl
        ld      b,15
        otir
        jp      vdp_wait
hmmm_01:    dw 0, 0, 0, 256, 512, 212
            db 0, 0, 0D0h
hmmm_10:    dw 0, 256, 0, 0, 512, 212
            db 0, 0, 0D0h

; テスト完了の演出: 100% → PASS (誤りがあれば FAIL) を点滅させて間をつくる
result_anim:
        ld      a,(skin)
        or      a
        jp      nz,sk_result
        call    center_pct              ; done = total なので 100%
        ld      b,40
        call    wait_n
        call    center_clear
        ld      a,1
        ld      (res_anim),a
        ld      hl,s_result
        ld      a,C_DIM
        ld      b,RCY - 25
        call    text_mid
        ld      hl,(err_cnt)
        ld      a,h
        or      l
        ld      hl,w_pass
        ld      de,s_allok
        ld      c,C_OK
        jr      z,.r1
        ld      hl,w_fail
        ld      de,s_ngfound
        ld      c,C_NG
.r1:    ld      (res_word),hl
        ld      a,c
        ld      (res_col),a
        ex      de,hl
        ld      b,RCY + 12
        call    text_mid
        ld      b,4                     ; 4 回点滅
.bl:    push    bc
        ld      a,(res_col)
        call    big_word
        ld      b,24
        call    wait_n
        ld      a,C_GRID
        call    big_word
        ld      b,8
        call    wait_n
        pop     bc
        djnz    .bl
        ld      a,(res_col)
        call    big_word
        ld      b,60
        call    wait_n
        xor     a
        ld      (res_anim),a
        ret

; B フレーム待つ (回転のリングは動かし続ける)
wait_n:
        push    bc
        call    wait_frame
        call    rotor_tick
        pop     bc
        djnz    wait_n
        ret

; A = 色。(res_word) の 4 文字を 7 セグメントでリングの中央に
big_word:
        ld      (bcol),a
        ld      hl,RCX - 42
        ld      (bx),hl
        ld      a,RCY - 14
        ld      (by),a
        ld      hl,(res_word)
.l:     ld      a,(hl)
        cp      0FFh
        ret     z
        push    hl
        call    big_digit
        ld      hl,(bx)
        ld      de,22
        add     hl,de
        ld      (bx),hl
        pop     hl
        inc     hl
        jr      .l
w_pass:     db 10, 11, 12, 12, 0FFh     ; P A S S
w_fail:     db 13, 11, 14, 15, 0FFh     ; F A I L

; 最初の誤りの文 -> sbuf
fmt_err:
        call    sb_init
        ld      de,s_err
        call    sb_str
        ld      ix,(ferr_unit)
        ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_VRAM
        jr      nz,.ram
        ld      de,s_vram_p
        call    sb_str
        ld      a,(ix+U_ARG)
        rrca
        rrca
        and     3
        call    hexd
        ld      a,(ix+U_ARG)
        and     3
        rrca
        rrca
        ld      b,a
        ld      a,(ferr_off + 1)
        or      b
        call    sb_hex2
        ld      a,(ferr_off)
        call    sb_hex2
        jr      .wr
.ram:   ld      de,s_slot
        call    sb_str
        ld      a,(ix+U_ID)
        call    sb_slot
        ld      de,s_seg
        ld      a,(ix+U_KIND)
        and     7Fh
        jr      z,.sg
        ld      de,s_page
.sg:    call    sb_str
        ld      l,(ix+U_ARG)
        ld      h,0
        call    sb_dec
        ld      de,s_plus
        call    sb_str
        ld      a,(ferr_off + 1)
        call    sb_hex2
        ld      a,(ferr_off)
        call    sb_hex2
.wr:    ld      de,s_w
        call    sb_str
        ld      a,(ferr_w)
        call    sb_hex2
        ld      de,s_r
        call    sb_str
        ld      a,(ferr_r)
        call    sb_hex2
        ld      hl,(err_cnt)
        dec     hl
        ld      a,h
        or      l
        ret     z
        ld      de,s_paren
        call    sb_str
        ld      hl,(err_cnt)
        call    sb_dec
        ld      de,s_errs
        jp      sb_str

; ###########################################################################
;  画面
draw_all:
        ld      a,(skin)
        or      a
        jp      nz,sk_draw_all
        ld      hl,RCX
        ld      (bm_cx),hl
        ld      a,RCY - 14
        ld      (bm_y),a
        FILLR   0, 0, 512, 212, C_BG
        ld      hl,0                    ; 方眼 (32 ドット x 16 ライン)
.gx:    ld      (rx),hl
        xor     a
        ld      (ry),a
        ld      hl,1
        ld      (rw),hl
        ld      a,212
        ld      (rh),a
        ld      a,C_GRID
        ld      (rcol),a
        call    vfill
        ld      hl,(rx)
        ld      de,32
        add     hl,de
        ld      a,h
        cp      2
        jr      c,.gx
        xor     a
.gy:    ld      (ry),a
        ld      hl,0
        ld      (rx),hl
        ld      hl,512
        ld      (rw),hl
        ld      a,1
        ld      (rh),a
        ld      a,C_GRID
        ld      (rcol),a
        call    vfill
        ld      a,(ry)
        add     a,16
        cp      212
        jr      c,.gy
        ; 見出し
        TEXT    24, 8, C_WHITE, "CYBERMEM"
        TEXT    96, 8, C_DIM, "V1.1"
        ld      hl,s_ready
        ld      a,C_ACC2
        call    status
        call    mach_str
        ld      hl,490
        ld      (tcx),hl
        ld      a,8
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,sbuf
        call    draw_str_r
        ; リングの飾り
        ld      b,0                     ; 目盛り 64 本
.tk:    push    bc
        ld      a,b
        and     7
        ld      a,R_TICKS
        jr      nz,.ts
        ld      a,R_TICKL
.ts:    ld      (r_in),a
        ld      a,R_TICK
        ld      (r_out),a
        ld      l,b
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      a,C_LINE
        call    spoke
        pop     bc
        inc     b
        ld      a,b
        cp      64
        jr      c,.tk
        ARC     85, 243, 1, C_WARN, R_YEL - 1, R_YEL + 1
        ARC     683, 143, 1, C_LINE, R_YEL - 1, R_YEL + 1
        ARC     0, 1024, 1, C_LINE, R_THIN, R_THIN
        ld      b,0                     ; 回るリング (16 本の線、パレットを回して動かす)
.rt:    push    bc
        ld      a,b
        and     3
        add     a,C_ROT
        ld      (a_col),a
        ld      l,b
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      (a_s),hl
        ld      hl,40
        ld      (a_n),hl
        ld      a,1
        ld      (a_step),a
        ld      a,R_ROT_IN
        ld      (r_in),a
        ld      a,R_ROT_OUT
        ld      (r_out),a
        call    arc
        pop     bc
        inc     b
        ld      a,b
        cp      16
        jr      c,.rt
        call    draw_units
        TEXT    14, 187, C_DIM, "1 BLOCK = 16KB"
        call    center_idle
        call    draw_slots
        ld      hl,s_foot
        ld      a,C_WHITE
        call    footer
        ; 四隅のかぎ
        FILLR   6, 3, 14, 1, C_ACC
        FILLR   6, 3, 2, 7, C_ACC
        FILLR   492, 3, 14, 1, C_ACC
        FILLR   504, 3, 2, 7, C_ACC
        FILLR   6, 208, 14, 1, C_ACC
        FILLR   6, 202, 2, 7, C_ACC
        FILLR   492, 208, 14, 1, C_ACC
        FILLR   504, 202, 2, 7, C_ACC
        ret

; 本体と VDP の文字 -> sbuf
mach_str:
        call    sb_init
        ld      a,(msxver)
        ld      de,s_msx2p
        cp      2
        jr      z,.mv
        ld      de,s_msxtr
        cp      3
        jr      z,.mv
        ld      de,s_msx2
.mv:    call    sb_str
        ld      de,s_slash
        call    sb_str
        ld      a,(vdpid)
        ld      de,s_v9958
        cp      2
        jr      z,.vd
        ld      de,s_v9938
.vd:    jp      sb_str

; HL = 文, A = 色 (見出しの下の行)
status:
        ld      c,a
        ld      a,(skin)
        or      a
        ld      a,c
        jp      nz,sk_status
        push    hl
        push    af
        FILLR   24, 19, 344, 8, C_BG
        pop     af
        pop     hl
        ld      (tcol),a
        ld      de,24
        ld      (tx),de
        ld      a,19
        ld      (ty),a
        jp      draw_str

; HL = 文, A = 色 (いちばん下の帯)
footer:
        ld      c,a
        ld      a,(skin)
        or      a
        ld      a,c
        jp      nz,sk_footer
        ld      a,(kj_ok)               ; 漢字 ROM があれば [S] SKIN も出す
        or      a
        jr      z,.f
        ld      de,s_foot
        or      a
        sbc     hl,de
        add     hl,de
        jr      nz,.f
        ld      hl,s_foot_s
.f:     ld      a,c
        push    hl
        push    af
        FILLR   0, FOOT_Y - 1, 512, 1, C_LINE
        FILLR   0, FOOT_Y, 512, 14, C_GRID
        pop     af
        pop     hl
        ld      (tcol),a
        ld      de,256
        ld      (tcx),de
        ld      a,FOOT_Y + 3
        ld      (ty),a
        jp      draw_str_c

; ---------------------------------------------------------------------------
;  リングの区画
draw_units:
        ld      ix,units
        ld      bc,(nunits)
.l:     ld      a,b
        or      c
        ret     z
        push    bc
        call    unit_color
        call    draw_unit
        ld      de,UNITSZ
        add     ix,de
        pop     bc
        dec     bc
        jr      .l

; IX -> A = 色
unit_color:
        ld      a,(ix+U_STAT)
        cp      ST_OK
        ld      b,C_OK
        jr      z,.r
        cp      ST_NG
        ld      b,C_NG
        jr      z,.r
        cp      ST_RUN
        ld      b,C_WARN
        jr      z,.r
        cp      ST_SKIP
        ld      b,C_LINE
        jr      z,.r
        ld      a,(ring_mode)
        or      a
        ld      b,C_OFF
        jr      nz,.r
        ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_VRAM
        ld      b,C_OK
        jr      z,.r
        ld      a,(ix+U_ID)
        call    dev_color
        ld      b,a
.r:     ld      a,b
        ret

; A = スロット -> A = 色 (カートリッジのスロット 1/2 = ACC、本体 = ACC2)
dev_color:
        and     3
        dec     a
        cp      2
        ld      a,C_ACC
        ret     c
        ld      a,C_ACC2
        ret

; IX = 単位, A = 色
draw_unit:
        ld      b,a
        ld      a,(skin)
        or      a
        ld      a,b
        jp      nz,sk_unit
        ld      (a_col),a
        ld      l,(ix+U_S)
        ld      h,(ix+U_S+1)
        push    hl
        bit     7,(ix+U_KIND)
        jr      z,.n
        ld      de,1024
        jr      .e
.n:     ld      e,(ix+UNITSZ+U_S)
        ld      d,(ix+UNITSZ+U_S+1)
.e:     pop     hl
        ex      de,hl
        or      a
        sbc     hl,de                   ; HL = 本数, DE = 最初
        ld      b,0                     ; B = すき間
        ld      a,h
        or      a
        jr      nz,.g8
        ld      a,l
        cp      3
        jr      c,.g0
        cp      48
        jr      nc,.g8
        add     a,3
        ld      c,0
.dv:    sub     6
        jr      c,.dd
        inc     c
        jr      .dv
.dd:    ld      b,c
        jr      .g0
.g8:    ld      b,8
.g0:    push    hl
        ld      a,b
        srl     a
        ld      l,a
        ld      h,0
        add     hl,de
        ld      (a_s),hl
        pop     hl
        ld      e,b
        ld      d,0
        or      a
        sbc     hl,de
        ld      (a_n),hl
        ld      a,1
        ld      (a_step),a
        ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_VRAM
        jr      z,.v
        ld      a,R_RAM_IN
        ld      (r_in),a
        ld      a,R_RAM_OUT
        ld      (r_out),a
        jp      arc
.v:     ld      a,R_VR_IN
        ld      (r_in),a
        ld      a,R_VR_OUT
        ld      (r_out),a
        jp      arc

; ---------------------------------------------------------------------------
;  リングの中央
center_clear:
        FILLR   RCX - 56, RCY - 27, 112, 54, C_BG
        ret

center_idle:
        ld      a,(skin)
        or      a
        jp      nz,sk_center_idle
        call    center_clear
        ld      hl,s_total
        ld      a,C_DIM
        ld      b,RCY - 25
        call    text_mid
        ld      hl,(total_kb)
        ld      de,s_kb
        ld      a,C_WHITE
        ld      c,C_ACC2
        call    big_mid
        call    sb_init
        ld      de,s_vram_sp
        call    sb_str
        ld      hl,(vram_kb)
        call    sb_dec
        ld      de,s_kb
        call    sb_str
        ld      hl,sbuf
        ld      a,C_OK
        ld      b,RCY + 12
        jp      text_mid

center_pass:
        ld      a,(skin)
        or      a
        jp      nz,sk_center_pass
        call    center_clear
        call    sb_init
        ld      de,s_pass
        call    sb_str
        ld      a,(pass)
        add     a,'0'
        call    sb_ch
        ld      de,s_of3
        call    sb_str
        ld      hl,sbuf
        ld      a,C_ACC2
        ld      b,RCY - 25
        call    text_mid
        ld      a,(pass)
        ld      hl,s_p55
        cp      1
        jr      z,.p
        ld      hl,s_p00
        cp      2
        jr      z,.p
        ld      hl,s_padr
.p:     ld      a,C_DIM
        ld      b,RCY + 12
        call    text_mid
        jp      center_pct

center_pct:
        ld      a,(skin)
        or      a
        jp      nz,sk_center_pct
        FILLR   RCX - 56, RCY - 15, 112, 23, C_BG
        call    calc_pct
        ld      l,a
        ld      h,0
        ld      de,s_pct
        ld      a,C_WHITE
        ld      c,C_ACC2
        jp      big_mid

; done x 100 / total_u -> A
calc_pct:
        ld      hl,(done)
        ld      c,0
        add     hl,hl
        rl      c
        add     hl,hl
        rl      c                       ; x4
        ld      (acc),hl
        ld      a,c
        ld      (acc + 2),a
        add     hl,hl
        rl      c
        add     hl,hl
        rl      c
        add     hl,hl
        rl      c                       ; x32
        call    acc_add
        add     hl,hl
        rl      c                       ; x64
        call    acc_add
        ld      hl,(acc)
        ld      a,(acc + 2)
        ld      c,a
        ld      de,(total_u)
        ld      b,0
.d:     or      a
        sbc     hl,de
        ld      a,c
        sbc     a,0
        ld      c,a
        jr      c,.e
        inc     b
        jr      .d
.e:     ld      a,b
        cp      101
        ret     c
        ld      a,100
        ret
acc_add:
        push    hl
        push    bc
        ld      de,(acc)
        add     hl,de
        ld      (acc),hl
        ld      a,(acc + 2)
        adc     a,c
        ld      (acc + 2),a
        pop     bc
        pop     hl
        ret

; HL = 数, DE = 後ろの文字 (KB / %), A = 数字の色, C = 文字の色。リングの中央に大きな数字
big_mid:
        ld      (bcol),a
        ld      a,c
        ld      (sfx_col),a
        ld      (sfx),de
        call    fmt_dec                 ; DE = 数字の文字列
        ld      (bnum),de
        ex      de,hl
        call    strlen                  ; B = 桁数
        ld      a,b
        ld      (bdig),a
        ld      hl,(sfx)
        call    strlen
        ld      a,b                     ; 幅 = 桁 x 22 + 文字 x 8
        add     a,a
        add     a,a
        add     a,a
        ld      e,a
        ld      d,0
        ld      a,(bdig)
        ld      b,a
        ld      hl,0
        ld      bc,22
        or      a
        jr      z,.w1
.w0:    add     hl,bc
        dec     a
        jr      nz,.w0
.w1:    add     hl,de
        srl     h
        rr      l
        ex      de,hl
        ld      hl,(bm_cx)
        or      a
        sbc     hl,de
        ld      (bx),hl
        ld      a,(bm_y)
        ld      (by),a
        ld      hl,(bnum)
.dl:    ld      a,(hl)
        or      a
        jr      z,.sf
        push    hl
        sub     '0'
        call    big_digit
        ld      hl,(bx)
        ld      de,22
        add     hl,de
        ld      (bx),hl
        pop     hl
        inc     hl
        jr      .dl
.sf:    ld      hl,(bx)
        ld      (tx),hl
        ld      a,(bm_y)
        add     a,13
        ld      (ty),a
        ld      a,(sfx_col)
        ld      (tcol),a
        ld      hl,(sfx)
        jp      draw_str

; A = 0-9 を (bx), (by) に 7 セグメントで (消えている線は方眼の色)
big_digit:
        ld      e,a
        ld      d,0
        ld      hl,seg_mask
        add     hl,de
        ld      a,(hl)
        ld      (bmask),a
        ld      hl,seg_rect
        ld      b,7
.l:     push    bc
        ld      a,(bmask)
        rrca
        ld      (bmask),a
        ld      a,(bcol)
        jr      c,.on
        ld      a,C_GRID
.on:    ld      (rcol),a
        ld      e,(hl)
        inc     hl
        ld      d,0
        push    hl
        ld      hl,(bx)
        add     hl,de
        ld      (rx),hl
        pop     hl
        ld      a,(by)
        add     a,(hl)
        inc     hl
        ld      (ry),a
        ld      e,(hl)
        inc     hl
        ld      (rw),de
        ld      a,(hl)
        inc     hl
        ld      (rh),a
        push    hl
        call    vfill
        pop     hl
        pop     bc
        djnz    .l
        ret

; HL = 文, A = 色, B = y。リングの中央にそろえる
text_mid:
        ld      (tcol),a
        ld      a,b
        ld      (ty),a
        ld      de,RCX
        ld      (tcx),de
        jp      draw_str_c

; ---------------------------------------------------------------------------
;  右の欄: スロット別の容量とメモリマップ
draw_slots:
        ld      a,(skin)
        or      a
        jp      nz,sk_slots
        TEXT    PX, 38, C_ACC2, "SLOTS"
        FILLR   PX, 47, 150, 1, C_LINE
        ld      a,(ndev)
        inc     a
        ld      b,a
        xor     a
.h:     add     a,9
        djnz    .h
        ld      (rh),a
        ld      hl,PX
        ld      (rx),hl
        ld      a,51
        ld      (ry),a
        ld      hl,152
        ld      (rw),hl
        ld      a,C_BG
        ld      (rcol),a
        call    vfill
        ld      a,52
        ld      (row_y),a
        xor     a
        ld      (cur_dev),a
.dl:    ld      a,(cur_dev)
        ld      hl,ndev
        cp      (hl)
        jr      nc,.vr
        ld      e,a
        ld      d,0
        ld      hl,dev_id
        add     hl,de
        ld      a,(hl)
        ld      (cur_id),a
        call    dev_color
        ld      (rcol),a
        call    row_box
        call    sb_init
        ld      a,(cur_id)
        and     3
        dec     a
        cp      2
        ld      de,s_cart
        jr      c,.lb
        ld      de,s_main
.lb:    call    sb_str
        ld      a,(cur_id)
        call    sb_slot
        call    row_label
        ld      a,(cur_dev)
        ld      e,a
        ld      d,0
        ld      hl,dev_err
        add     hl,de
        ld      a,(hl)
        ld      hl,dev_kb
        add     hl,de
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ex      de,hl
        ld      c,a
        ld      a,(rcol)
        call    row_kb
        ld      hl,cur_dev
        inc     (hl)
        ld      a,(row_y)
        add     a,9
        ld      (row_y),a
        jr      .dl
.vr:    ld      a,C_OK
        ld      (rcol),a
        call    row_box
        call    sb_init
        ld      de,s_vram
        call    sb_str
        call    row_label
        ld      hl,(vram_kb)
        ld      a,(vram_err)
        ld      c,a
        ld      a,C_OK
        call    row_kb
        ; メモリマップ
        ld      a,(row_y)
        add     a,11
        ld      (map_y),a
        ld      (ty),a
        ld      hl,PX
        ld      (tx),hl
        ld      a,C_ACC2
        ld      (tcol),a
        ld      hl,s_map
        call    draw_str
        ld      a,(map_y)
        add     a,9
        ld      (ry),a
        ld      hl,PX
        ld      (rx),hl
        ld      hl,150
        ld      (rw),hl
        ld      a,1
        ld      (rh),a
        ld      a,C_LINE
        ld      (rcol),a
        call    vfill
        ld      a,(map_y)
        add     a,11
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,PX + 28 + 6
        ld      b,'0'
.ch:    ld      (tx),hl
        push    hl
        push    bc
        ld      a,'P'
        call    draw_char
        ld      hl,(tx)
        ld      de,8
        add     hl,de
        ld      (tx),hl
        pop     bc
        push    bc
        ld      a,b
        call    draw_char
        pop     bc
        pop     hl
        ld      de,30
        add     hl,de
        inc     b
        ld      a,b
        cp      '4'
        jr      c,.ch
        ld      a,(map_y)
        add     a,20
        ld      (row_y),a
        ld      ix,slot_tab
        ld      a,(nslots)
        ld      b,a
.ml:    push    bc
        bit     7,(ix+S_ID)
        jr      z,.show
        ld      a,(ix+S_PG+0)
        or      (ix+S_PG+1)
        or      (ix+S_PG+2)
        or      (ix+S_PG+3)
        jr      z,.mn
.show:  ld      a,(row_y)
        cp      196 - 8
        jr      nc,.mn
        call    map_row
        ld      a,(row_y)
        add     a,9
        ld      (row_y),a
.mn:    ld      de,SLOTSZ
        add     ix,de
        pop     bc
        djnz    .ml
        ret

; 行の左の四角 (色は rcol)
row_box:
        ld      hl,PX
        ld      (rx),hl
        ld      a,(row_y)
        ld      (ry),a
        ld      hl,8
        ld      (rw),hl
        ld      a,7
        ld      (rh),a
        jp      vfill

row_label:
        ld      hl,PX + 14
        ld      (tx),hl
        ld      a,(row_y)
        ld      (ty),a
        ld      a,C_WHITE
        ld      (tcol),a
        ld      hl,sbuf
        jp      draw_str

; HL = KB, C = 1 なら ERR, A = 色。右にそろえる
row_kb:
        ld      (tcol),a
        ld      a,c
        or      a
        jr      z,.kb
        ld      a,C_NG
        ld      (tcol),a
        ld      hl,s_errw
        jr      .d
.kb:    push    hl
        call    sb_init
        pop     hl
        call    sb_dec
        ld      de,s_kb
        call    sb_str
        ld      hl,sbuf
.d:     ld      de,498
        ld      (tcx),de
        ld      a,(row_y)
        ld      (ty),a
        jp      draw_str_r

; IX = スロットの表 -> メモリマップの 1 行 (row_y)
map_row:
        call    sb_init
        ld      a,(ix+S_ID)
        call    sb_slot
        ld      hl,PX
        ld      (tx),hl
        ld      a,(row_y)
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,sbuf
        call    draw_str
        ld      hl,PX + 28
        ld      (mx),hl
        ld      b,0
.l:     push    bc
        push    ix
        ld      e,b
        ld      d,0
        add     ix,de
        ld      a,(ix+S_PG)
        pop     ix
        ld      (mcls),a
        ; 色: 空 = 方眼, RAM/MAP = スロットの色, ほか = 線の色
        ld      c,C_DIM
        ld      e,C_GRID
        or      a
        jr      z,.c
        cp      CLS_RAM
        jr      z,.cr
        cp      CLS_MAP
        jr      z,.cr
        ld      c,C_WHITE
        ld      e,C_LINE
        jr      .c
.cr:    ld      a,(ix+S_ID)
        call    dev_color
        ld      e,a
        ld      c,C_BG
.c:     ld      a,e
        ld      (rcol),a
        ld      a,c
        ld      (tcol),a
        ld      hl,(mx)
        ld      (rx),hl
        ld      a,(row_y)
        ld      (ry),a
        ld      hl,28
        ld      (rw),hl
        ld      a,8
        ld      (rh),a
        call    vfill
        ld      hl,(mx)
        inc     hl
        inc     hl
        ld      (tx),hl
        ld      a,(mcls)
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,hl
        ld      de,cls_names
        add     hl,de
        call    draw_str
        ld      hl,(mx)
        ld      de,30
        add     hl,de
        ld      (mx),hl
        pop     bc
        inc     b
        ld      a,b
        cp      4
        jr      c,.l
        ret

; ---------------------------------------------------------------------------
;  配色と回るリング
apply_theme:
        ld      hl,pal_base
        ld      de,pal_buf
        ld      bc,32
        ldir
        ld      a,(skin)
        or      a
        jr      nz,.sk
        ld      a,(theme)
        ld      l,a
        add     a,a
        add     a,l
        add     a,a
        add     a,a                     ; x12
        ld      l,a
        ld      h,0
        ld      de,themes
        add     hl,de
        ld      de,pal_buf + 2
        ld      bc,12
        ldir
.rb:    call    rotor_build
        ld      hl,pal_buf
        jp      set_pal
.sk:    dec     a                       ; 外装: 1 つ 14 バイト ((外装 - 1) x 3 + 配色)
        ld      c,a
        add     a,a
        add     a,c
        ld      c,a
        ld      a,(theme)
        add     a,c
        ld      l,a
        ld      h,0
        add     hl,hl
        ld      d,h
        ld      e,l
        add     hl,hl
        add     hl,hl
        add     hl,hl
        or      a
        sbc     hl,de
        ld      de,sk_themes
        add     hl,de
        ld      de,pal_buf + 2
        ld      bc,12
        ldir
        ld      de,pal_buf + C_OFF * 2
        ldi
        ldi
        jr      .rb

; 4 フレームに 1 回、回るリングを 1 つ進める
rotor_tick:
        ld      hl,rot_div
        inc     (hl)
        ld      a,(hl)
        and     3
        ret     nz
rotor_step:
        ld      hl,rot_t
        inc     (hl)
        call    rotor_build
        ld      a,C_ROT                 ; パレット 12-15 だけ書く
        out     (99h),a
        ld      a,80h + 16
        out     (99h),a
        ld      hl,pal_buf + C_ROT * 2
        ld      bc,8 << 8 | 9Ah
        otir
        ret

; pal_buf の 12-15: (rot_t & 3) = 明るい色, その 1 つ前 = 線の色, ほか = 背景
rotor_build:
        ld      a,(rot_t)
        ld      c,a
        ld      b,0
.l:     ld      a,c
        sub     b
        and     3
        ld      hl,pal_buf + C_ACC * 2
        jr      z,.s
        cp      1
        ld      hl,pal_buf + C_LINE * 2
        jr      z,.s
        ld      hl,pal_buf + C_BG * 2
.s:     ld      a,b
        add     a,C_ROT
        add     a,a
        ld      e,a
        ld      d,0
        push    hl
        ld      hl,pal_buf
        add     hl,de
        ex      de,hl
        pop     hl
        ld      a,(hl)
        ld      (de),a
        inc     hl
        inc     de
        ld      a,(hl)
        ld      (de),a
        inc     b
        ld      a,b
        cp      4
        jr      c,.l
        ret

; ###########################################################################
;  VDP
wrvdp:  ; B = 値, C = レジスタ
        ld      a,b
        out     (99h),a
        ld      a,c
        or      80h
        out     (99h),a
        ret

; パレット 16 色: HL = 表 (R << 4 | B, G の順)
set_pal:
        xor     a
        out     (99h),a
        ld      a,80h + 16
        out     (99h),a
        ld      bc,32 << 8 | 9Ah
        otir
        ret

; S#0 のフレームフラグを待つ
wait_frame:
        in      a,(99h)
        rlca
        jr      nc,wait_frame
        ret

; VDP コマンドの終わりを待つ (S#2 の CE)
vdp_wait:
        ld      a,2
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
.w:     in      a,(99h)
        rrca
        jr      c,.w
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ret

; R#17 = A (自動で番号が増える)。C = 9Bh
vdp_regs:
        out     (99h),a
        ld      a,80h + 17
        out     (99h),a
        ld      c,9Bh
        ret

; 四角を塗る (LMMV): (rx), (ry), (rw), (rh), (rcol)
vfill:
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        ld      hl,(rx)
        out     (c),l
        out     (c),h
        ld      a,(ry)
        out     (c),a
        ld      a,(ypage)
        out     (c),a
        ld      hl,(rw)
        out     (c),l
        out     (c),h
        ld      a,(rh)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(rcol)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,80h
        out     (c),a
        ret

; call fill_i / dw x / db y / dw w / db h, 色
fill_i:
        ex      (sp),hl
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        ld      (rx),de
        ld      a,(hl)
        inc     hl
        ld      (ry),a
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        ld      (rw),de
        ld      a,(hl)
        inc     hl
        ld      (rh),a
        ld      a,(hl)
        inc     hl
        ld      (rcol),a
        ex      (sp),hl
        jp      vfill

; 線 (LINE): (lx1), (ly1) - (lx2), (ly2), (lcol)
vline:
        ld      hl,(lx2)
        ld      de,(lx1)
        or      a
        sbc     hl,de
        ld      b,0
        jr      nc,.x1
        ld      b,4                     ; 左へ
        ex      de,hl
        ld      hl,0
        or      a
        sbc     hl,de
.x1:    ld      (l_nx),hl
        ld      a,(ly1)
        ld      c,a
        ld      a,(ly2)
        sub     c
        jr      nc,.y1
        neg
        set     3,b                     ; 上へ
.y1:    ld      e,a
        ld      d,0
        ld      hl,(l_nx)
        or      a
        sbc     hl,de
        jr      nc,.xm
        set     0,b                     ; 縦が長い
        ld      hl,(l_nx)
        ld      (l_ny),hl
        ld      (l_nx),de
        jr      .go
.xm:    ld      (l_ny),de
.go:    call    vdp_wait
        ld      a,36
        call    vdp_regs
        ld      hl,(lx1)
        out     (c),l
        out     (c),h
        ld      a,(ly1)
        out     (c),a
        ld      a,(ypage)
        out     (c),a
        ld      hl,(l_nx)
        out     (c),l
        out     (c),h
        ld      hl,(l_ny)
        out     (c),l
        out     (c),h
        ld      a,(lcol)
        out     (c),a
        out     (c),b
        ld      a,70h
        out     (c),a
        ret

; ---------------------------------------------------------------------------
;  リング: 角度は 0-1023 (0 = 真上、時計回り)。横は r、縦は r/2 (SCREEN 7 のドットは横長でないので)
; HL = 角度 -> A = |sin| (0-255), Cy = 負
sinv:
        ld      a,h
        and     3
        ld      b,a
        ld      a,l
        bit     0,b
        jr      z,.q02
        neg
        ld      e,a
        ld      d,0
        or      a
        jr      nz,.ix
        inc     d
        jr      .ix
.q02:   ld      e,a
        ld      d,0
.ix:    ld      hl,qsin
        add     hl,de
        ld      a,(hl)
        bit     1,b
        jr      z,.pos
        scf
        ret
.pos:   or      a
        ret

; HL = 角度, A = 半径 -> (px), (py)
polar:
        ld      (pr),a
        ld      (pang),hl
        call    sinv
        push    af
        ld      e,a
        ld      a,(pr)
        ld      h,a
        call    mul8
        ld      de,128
        add     hl,de
        ld      e,h
        ld      d,0
        pop     af
        ld      hl,RCX
        jr      c,.xn
        add     hl,de
        jr      .xs
.xn:    or      a
        sbc     hl,de
.xs:    ld      (px),hl
        ld      hl,(pang)
        inc     h
        call    sinv
        push    af
        ld      e,a
        ld      a,(pr)
        ld      h,a
        call    mul8
        ld      de,256
        add     hl,de
        srl     h
        ld      e,h
        pop     af
        ld      a,RCY
        jr      c,.yp
        sub     e
        jr      .ys
.yp:    add     a,e
.ys:    ld      (py),a
        ret

; HL = H x E
mul8:
        ld      d,0
        ld      l,d
        ld      b,8
.l:     add     hl,hl
        jr      nc,.n
        add     hl,de
.n:     djnz    .l
        ret

; HL = 角度, A = 色, (r_in)-(r_out) の線を 1 本
spoke:
        ld      (lcol),a
        ld      (sang),hl
        ld      a,(r_in)
        call    polar
        ld      hl,(px)
        ld      (lx1),hl
        ld      a,(py)
        ld      (ly1),a
        ld      hl,(sang)
        ld      a,(r_out)
        call    polar
        ld      hl,(px)
        ld      (lx2),hl
        ld      a,(py)
        ld      (ly2),a
        jp      vline

; (a_s) から (a_n) 本、(a_step) おきに (a_col) で
arc:
        ld      hl,(a_s)
        ld      (a_cur),hl
        ld      hl,(a_n)
        ld      (a_left),hl
.l:     ld      hl,(a_left)
        ld      a,h
        or      l
        ret     z
        dec     hl
        ld      (a_left),hl
        ld      hl,(a_cur)
        ld      a,(a_col)
        call    spoke
        ld      hl,(a_cur)
        ld      a,(a_step)
        ld      e,a
        ld      d,0
        add     hl,de
        ld      (a_cur),hl
        jr      .l

; call arc_i / dw 最初, 本数 / db おき, 色, 内, 外
arc_i:
        ex      (sp),hl
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        ld      (a_s),de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        ld      (a_n),de
        ld      a,(hl)
        inc     hl
        ld      (a_step),a
        ld      a,(hl)
        inc     hl
        ld      (a_col),a
        ld      a,(hl)
        inc     hl
        ld      (r_in),a
        ld      a,(hl)
        inc     hl
        ld      (r_out),a
        ex      (sp),hl
        jp      arc

; ---------------------------------------------------------------------------
;  文字 (8x8、BIOS のフォント)。背景は透明 (LMMC + TIMP で色 0 を書かない)
; A = 文字, (tx), (ty), (tcol)
draw_char:
        push    hl
        push    bc
        push    de
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      de,(CGTABL)
        add     hl,de
        ld      a,(tcol)
        ld      e,a
        ld      d,(hl)
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        push    hl
        ld      hl,(tx)
        out     (c),l
        out     (c),h
        pop     hl
        ld      a,(ty)
        out     (c),a
        ld      a,(ypage)
        out     (c),a
        ld      a,8
        out     (c),a
        xor     a
        out     (c),a
        ld      a,8
        out     (c),a
        xor     a
        out     (c),a
        bit     7,d
        ld      a,0
        jr      z,.c0
        ld      a,e
.c0:    out     (c),a
        xor     a
        out     (c),a
        ld      a,0B8h                  ; LMMC + TIMP
        out     (c),a
        ld      a,2
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ld      a,44 + 80h
        out     (99h),a
        ld      a,80h + 17
        out     (99h),a
        ld      c,8
        ld      b,7
        sla     d
        jr      .px
.row:   inc     hl
        ld      d,(hl)
        ld      b,8
.px:    in      a,(99h)
        rlca
        jr      nc,.px
        sla     d
        ld      a,0
        jr      nc,.o
        ld      a,e
.o:     out     (9Bh),a
        djnz    .px
        dec     c
        jr      nz,.row
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        pop     de
        pop     bc
        pop     hl
        ret

; HL = 文字列 (0 終わり)。終わると HL は 0 を指す
draw_str:
        ld      a,(hl)
        or      a
        ret     z
        call    draw_char
        inc     hl
        push    hl
        ld      hl,(tx)
        ld      de,8
        add     hl,de
        ld      (tx),hl
        pop     hl
        jr      draw_str

; HL = 文字列を (tcx) の中央に
draw_str_c:
        push    hl
        call    strlen
        ld      l,b
        ld      h,0
        add     hl,hl
        add     hl,hl
        ex      de,hl
        ld      hl,(tcx)
        or      a
        sbc     hl,de
        ld      (tx),hl
        pop     hl
        jp      draw_str

; HL = 文字列の右端を (tcx) に
draw_str_r:
        push    hl
        call    strlen
        ld      l,b
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ex      de,hl
        ld      hl,(tcx)
        or      a
        sbc     hl,de
        ld      (tx),hl
        pop     hl
        jp      draw_str

; HL -> B = 長さ
strlen:
        push    hl
        ld      b,0
.l:     ld      a,(hl)
        or      a
        jr      z,.e
        inc     b
        inc     hl
        jr      .l
.e:     pop     hl
        ret

; call text_i / dw x / db y, 色 / db "文", 0
text_i:
        ex      (sp),hl
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        ld      (tx),de
        ld      a,(hl)
        inc     hl
        ld      (ty),a
        ld      a,(hl)
        inc     hl
        ld      (tcol),a
        call    draw_str
        inc     hl
        ex      (sp),hl
        ret

; ---------------------------------------------------------------------------
;  文字列を作る (sbuf)
sb_init:
        ld      hl,sbuf
        ld      (sbp),hl
        ld      (hl),0
        ret
sb_ch:
        push    hl
        ld      hl,(sbp)
        ld      (hl),a
        inc     hl
        ld      (hl),0
        ld      (sbp),hl
        pop     hl
        ret
sb_str:
        ld      a,(de)
        or      a
        ret     z
        call    sb_ch
        inc     de
        jr      sb_str
sb_dec:
        call    fmt_dec
        jr      sb_str
sb_hex2:
        push    af
        rrca
        rrca
        rrca
        rrca
        call    hexd
        pop     af
hexd:
        and     0Fh
        add     a,'0'
        cp      '9' + 1
        jr      c,.o
        add     a,7
.o:     jr      sb_ch
; A = スロット -> "3-0" / "1"
sb_slot:
        push    af
        and     3
        add     a,'0'
        call    sb_ch
        pop     af
        bit     7,a
        ret     z
        push    af
        ld      a,'-'
        call    sb_ch
        pop     af
        rrca
        rrca
        and     3
        add     a,'0'
        jr      sb_ch

; HL -> DE = 10 進の文字列 (先頭の 0 なし)
fmt_dec:
        ld      de,numbuf + 6
        xor     a
        ld      (de),a
.l:     push    de
        ld      c,10
        call    div16_8
        pop     de
        dec     de
        add     a,'0'
        ld      (de),a
        ld      a,h
        or      l
        jr      nz,.l
        ret
; HL / C -> HL, A = 余り
div16_8:
        xor     a
        ld      b,16
.d:     add     hl,hl
        rla
        cp      c
        jr      c,.n
        sub     c
        inc     l
.n:     djnz    .d
        ret

; ---------------------------------------------------------------------------
;  キー (割り込みを止めているのでキーマトリクスを直接読む)
; -> A = 押されたばかりのキー (bit0 ESC, bit1 SPACE, bit2 C, bit3 STOP)
read_keys:
        call    key_state
        ld      b,a
        ld      a,(kprev)
        cpl
        and     b
        ld      c,a
        ld      a,b
        ld      (kprev),a
        ld      a,c
        ret
key_state:
        ld      c,0
        ld      a,7
        call    key_row
        bit     2,a
        jr      nz,.k1
        set     0,c
.k1:    bit     4,a
        jr      nz,.k2
        set     3,c
.k2:    ld      a,8
        call    key_row
        bit     0,a
        jr      nz,.k3
        set     1,c
.k3:    ld      a,3
        call    key_row
        bit     0,a
        jr      nz,.k4
        set     2,c
.k4:    ld      a,5
        call    key_row
        bit     0,a
        jr      nz,.k5
        set     4,c
.k5:    ld      a,c
        ret
key_row:
        ld      b,a
        in      a,(0AAh)
        and     0F0h
        or      b
        out     (0AAh),a
        in      a,(0A9h)
        ret

        include "skin.asm"
        include "airdeskq.inc"

; ###########################################################################
;  データ
qsin:   ; sin (0-90 度を 256 等分) x 255
        db      0, 2, 3, 5, 6, 8, 9, 11, 13, 14, 16, 17, 19, 20, 22, 23
        db      25, 27, 28, 30, 31, 33, 34, 36, 37, 39, 41, 42, 44, 45, 47, 48
        db      50, 51, 53, 54, 56, 57, 59, 60, 62, 63, 65, 67, 68, 70, 71, 73
        db      74, 76, 77, 79, 80, 81, 83, 84, 86, 87, 89, 90, 92, 93, 95, 96
        db      98, 99, 100, 102, 103, 105, 106, 108, 109, 110, 112, 113, 115, 116, 117, 119
        db      120, 122, 123, 124, 126, 127, 128, 130, 131, 132, 134, 135, 136, 138, 139, 140
        db      142, 143, 144, 146, 147, 148, 149, 151, 152, 153, 154, 156, 157, 158, 159, 161
        db      162, 163, 164, 165, 167, 168, 169, 170, 171, 172, 174, 175, 176, 177, 178, 179
        db      180, 181, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196
        db      197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 208, 209, 210, 211
        db      212, 213, 214, 215, 215, 216, 217, 218, 219, 220, 220, 221, 222, 223, 223, 224
        db      225, 226, 226, 227, 228, 228, 229, 230, 231, 231, 232, 232, 233, 234, 234, 235
        db      236, 236, 237, 237, 238, 238, 239, 240, 240, 241, 241, 242, 242, 243, 243, 244
        db      244, 244, 245, 245, 246, 246, 247, 247, 247, 248, 248, 248, 249, 249, 249, 250
        db      250, 250, 251, 251, 251, 252, 252, 252, 252, 252, 253, 253, 253, 253, 253, 254
        db      254, 254, 254, 254, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
        db      255

; 7 セグメント: 0-9 のビット (bit0 = a ... bit6 = g) と、各線の x, y, 幅, 高さ
seg_mask:   db 3Fh, 06h, 5Bh, 4Fh, 66h, 6Dh, 7Dh, 07h, 7Fh, 6Fh
            db 73h, 77h, 6Dh, 71h, 06h, 38h  ; P A S F I L
seg_rect:   db 3, 0, 12, 3          ; a
            db 14, 2, 4, 8          ; b
            db 14, 11, 4, 8         ; c
            db 3, 18, 12, 3         ; d
            db 0, 11, 4, 8          ; e
            db 0, 2, 4, 8           ; f
            db 3, 9, 12, 3          ; g

cls_names:  db "---", 0, "ROM", 0, "RAM", 0, "MAP", 0, "BIO", 0, "BAS", 0, "SUB", 0, "DSK", 0, "FM ", 0

; パレット: 0 と 7-11 は固定、1-6 は配色、12-15 は回るリング
pal_base:
        PAL 0,0,0
        PAL 0,0,1
        PAL 1,0,2
        PAL 3,1,5
        PAL 5,2,7
        PAL 7,2,6
        PAL 4,3,5
        PAL 7,7,7
        PAL 7,6,1
        PAL 2,7,4
        PAL 7,1,2
        PAL 1,1,2
        PAL 0,0,1
        PAL 0,0,1
        PAL 0,0,1
        PAL 0,0,1
themes: ; 背景, 方眼, 線, 明るい色, 2 番目の色, 薄い文字
        PAL 0,0,1
        PAL 1,0,2
        PAL 3,1,5
        PAL 5,2,7
        PAL 7,2,6
        PAL 4,3,5
        ; シアン
        PAL 0,0,1
        PAL 0,1,2
        PAL 1,2,5
        PAL 1,5,7
        PAL 2,7,6
        PAL 3,4,5
        ; アンバー
        PAL 1,0,0
        PAL 2,1,0
        PAL 4,2,0
        PAL 7,4,1
        PAL 7,6,2
        PAL 5,4,3
; 外装の配色: 背景, 方眼, 線, 明るい色, 2 番目の色, 薄い文字, 消えている区画
sk_themes:
        ; 接続端末: 赤橙 / 紫 / 青
        PAL 1,0,0
        PAL 2,0,0
        PAL 4,1,0
        PAL 7,3,0
        PAL 7,5,1
        PAL 5,3,2
        PAL 2,1,1
        PAL 1,0,1
        PAL 2,0,2
        PAL 4,1,4
        PAL 7,2,6
        PAL 7,5,7
        PAL 5,3,5
        PAL 2,1,2
        PAL 0,0,1
        PAL 0,0,2
        PAL 1,2,4
        PAL 2,5,7
        PAL 5,7,7
        PAL 3,4,5
        PAL 1,1,2
        ; 琥珀: 琥珀 / 緑 / シアン
        PAL 1,0,0
        PAL 2,1,0
        PAL 4,2,0
        PAL 7,5,0
        PAL 7,6,3
        PAL 5,4,2
        PAL 2,1,0
        PAL 0,1,0
        PAL 0,2,0
        PAL 1,4,1
        PAL 3,7,2
        PAL 6,7,5
        PAL 3,5,3
        PAL 1,2,1
        PAL 0,0,1
        PAL 0,1,2
        PAL 1,3,4
        PAL 2,6,7
        PAL 6,7,7
        PAL 3,4,5
        PAL 1,1,2
std_pal:
        PAL 0,0,0
        PAL 0,0,0
        PAL 1,6,1
        PAL 3,7,3
        PAL 1,1,7
        PAL 2,3,7
        PAL 5,1,1
        PAL 2,6,7
        PAL 7,1,1
        PAL 7,3,3
        PAL 6,6,1
        PAL 6,6,4
        PAL 1,4,1
        PAL 6,2,5
        PAL 5,5,5
        PAL 7,7,7

s_novram:   db "CYBERMEM needs 128KB VRAM (SCREEN 7).", 13, 10, 0
s_opll:     db "OPLL"
s_ready:    db ">> SYSTEM READY", 0
s_scan:     db ">> SCANNING...", 0
s_done:     db ">> COMPLETE   [SPACE] RETEST   [ESC] EXIT", 0
s_abort:    db ">> ABORTED", 0
s_foot:     db "[SPACE] RUN TEST     [C] COLOR     [ESC] EXIT", 0
s_foot_s:   db "[SPACE] RUN TEST   [C] COLOR   [S] SKIN   [ESC] EXIT", 0
s_foot_test: db "TESTING...   [ESC] ABORT", 0
s_noerr:    db "ALL MEMORY OK - NO ERRORS", 0
s_result:   db "TEST RESULT", 0
s_allok:    db "NO ERRORS", 0
s_ngfound:  db "ERRORS FOUND", 0
s_msx2:     db "MSX2", 0
s_msx2p:    db "MSX2+", 0
s_msxtr:    db "MSX TURBO R", 0
s_slash:    db " / ", 0
s_v9938:    db "V9938", 0
s_v9958:    db "V9958", 0
s_total:    db "TOTAL RAM", 0
s_kb:       db "KB", 0
s_pct:      db "%", 0
s_vram:     db "VRAM", 0
s_vram_sp:  db "VRAM ", 0
s_vram_p:   db "VRAM +", 0
s_main:     db "MAIN ", 0
s_cart:     db "CART ", 0
s_map:      db "MEMORY MAP", 0
s_errw:     db "ERR", 0
s_pass:     db "PASS ", 0
s_of3:      db "/3", 0
s_p55:      db "PATTERN 55/AA", 0
s_p00:      db "PATTERN 00/FF", 0
s_padr:     db "PATTERN ADDR", 0
s_err:      db "ERR ", 0
s_slot:     db "SLOT ", 0
s_seg:      db " SEG ", 0
s_page:     db " PAGE ", 0
s_plus:     db " +", 0
s_w:        db "  W:", 0
s_r:        db " R:", 0
s_paren:    db "  (", 0
s_errs:     db " ERRORS)", 0

        ifdef DEBUG
; A を 1 文字出す (レジスタはすべて守る)
dbg_put:
        push    bc
        push    de
        push    hl
        push    ix
        push    iy
        call    CHPUT
        pop     iy
        pop     ix
        pop     hl
        pop     de
        pop     bc
        di
        ret
; 改行して A (スロット) を 16 進 2 桁と ":" で出す
dbg_slot:
        push    af
        push    af
        ld      a,13
        call    dbg_put
        ld      a,10
        call    dbg_put
        pop     af
        push    af
        rrca
        rrca
        rrca
        rrca
        call    dbg_hex
        pop     af
        call    dbg_hex
        ld      a,':'
        call    dbg_put
        pop     af
        ret
dbg_hex:
        and     15
        add     a,'0'
        cp      '9' + 1
        jr      c,.o
        add     a,7
.o:     jp      dbg_put
; 調べ終わり: "OK" を出してキーを待つ (写真を撮れるように)
dbg_end:
        ld      hl,dbg_s_ok
.l:     ld      a,(hl)
        or      a
        jr      z,.k
        call    dbg_put
        inc     hl
        jr      .l
.k:     ei
        call    CHGET
        di
        ret
dbg_s_ok:   db 13, 10, "SCAN OK. PRESS A KEY", 0
        endif

save_sp:    dw 0
code_end:

; ###########################################################################
;  変数 (起動時に 0 にする)
var_start:
orig_mode:  ds 1
msxver:     ds 1
vdpid:      ds 1
vram_kb:    ds 2
mapsup:     ds 2
p1seg:      ds 1
p2seg:      ds 1
p3seg:      ds 1
p1slot:     ds 1
nslots:     ds 1
cur_id:     ds 1
wt_v:       ds 1
sa_hl:      ds 2
sa_op:      ds 1
sa_val:     ds 1
w0_a8:      ds 1
w0_sub:     ds 1
w0_exp:     ds 1
w0_p6:      ds 1
ndev:       ds 1
cur_dev:    ds 1
nunits:     ds 2
nram:       ds 2
vr_units:   ds 2
total_kb:   ds 2
cs_n:       ds 2
cs_q:       ds 2
cs_r:       ds 2
cs_s:       ds 2
cs_e:       ds 2
theme:      ds 1
kprev:      ds 1
rot_div:    ds 1
rot_t:      ds 1
ring_mode:  ds 1
res_anim:   ds 1
res_col:    ds 1
res_word:   ds 2
test_end:   ds 1
pass:       ds 1
pat_kind:   ds 1
pat1:       ds 1
pat2:       ds 1
done:       ds 2
total_u:    ds 2
acc:        ds 3
cur_unit:   ds 2
prev_st:    ds 1
u_err:      ds 1
err_cnt:    ds 2
ferr_ok:    ds 1
ferr_unit:  ds 2
ferr_off:   ds 2
ferr_w:     ds 1
ferr_r:     ds 1
vram_err:   ds 1
t_base:     ds 2
t_excl:     ds 1
t_ci:       ds 1
t_chunk:    ds 2
va_m:       ds 1
vr_y:       ds 2
vr_sx:      ds 2
vr_fx:      ds 2
vr_val:     ds 1
vr_tmp:     ds 1
ypage:      ds 1
rx:         ds 2
ry:         ds 1
rw:         ds 2
rh:         ds 1
rcol:       ds 1
lx1:        ds 2
ly1:        ds 1
lx2:        ds 2
ly2:        ds 1
lcol:       ds 1
l_nx:       ds 2
l_ny:       ds 2
pr:         ds 1
pang:       ds 2
px:         ds 2
py:         ds 1
sang:       ds 2
r_in:       ds 1
r_out:      ds 1
a_s:        ds 2
a_n:        ds 2
a_step:     ds 1
a_col:      ds 1
a_cur:      ds 2
a_left:     ds 2
tx:         ds 2
ty:         ds 1
tcol:       ds 1
tcx:        ds 2
bx:         ds 2
by:         ds 1
bcol:       ds 1
bmask:      ds 1
bdig:       ds 1
bnum:       ds 2
sfx:        ds 2
sfx_col:    ds 1
row_y:      ds 1
map_y:      ds 1
mx:         ds 2
mcls:       ds 1
sbp:        ds 2
sbuf:       ds 80
numbuf:     ds 8
pal_buf:    ds 32
skin:       ds 1            ; 0 = HUD, 1 = 接続端末, 2 = 琥珀
kj_ok:      ds 1            ; 漢字 ROM がある
kbuf:       ds 32
krow:       ds 32
px_first:   ds 1
k_w:        ds 2
k_h:        ds 1
kscl:       ds 1
k_c:        ds 1
k_rep:      ds 1
bm_cx:      ds 2
bm_y:       ds 1
stage:      ds 1
res_kstr:   ds 2
res_x:      ds 2
res_y:      ds 1
stripe_c:   ds 1
sk_sx:      ds 2
sk_sy:      ds 1
sk_sw:      ds 2
sk_sh:      ds 1
st_l:       ds 1
st_i:       ds 2
st_x:       ds 2
pl_c:       ds 1
pl_x:       ds 2
pl_y:       ds 1
a_rows:     ds 1
a_px:       ds 1
a_py:       ds 1
a_w:        ds 1
a_h:        ds 1
a_lab:      ds 1
g_idx:      ds 2
g_last:     ds 1
ngrp:       ds 1
grp_dev:    ds 8
grp_first:  ds 16
grp_cnt:    ds 16
grp_y:      ds 8
b_minh:     ds 1
b_tier:     ds 2
g_y:        ds 1
g_cur:      ds 1
g_cur2:     ds 1
g_dev:      ds 1
g_id:       ds 1
g_err:      ds 1
g_lines:    ds 1
g_px:       ds 1
g_py:       ds 1
g_pl:       ds 1
g_tdy:      ds 1
g_left:     ds 2
g_ly:       ds 1
g_k:        ds 1
g_n:        ds 1
g_end:      ds 2
g_ln:       ds 1
g_fill:     ds 1
g_col:      ds 1
dev_id:     ds MAXDEV
dev_kb:     ds MAXDEV * 2
dev_err:    ds MAXDEV
msave:      ds 256
slot_tab:   ds SLOTSZ * MAXSLOT
units:      ds UNITSZ * (MAXUNIT + 1)
var_end:

        assert  var_end <= 0C000h

; ページ 3 (C400h から): 琥珀のスキンと外装の漢字の文字列。Disk BASIC の HIMEM (実機 DE6Fh) より十分下に
        ds      0C400h - $
        include "skin_b.asm"
prog_end:
        assert  prog_end <= 0D000h
