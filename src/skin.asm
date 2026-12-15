; ###########################################################################
;  スキン (外装): 0 = HUD のリング, 1 = 接続端末 (斜めの端子板), 2 = 琥珀色のセル
;  漢字は本体の漢字 ROM (JIS 第 1 水準, ポート D8h/D9h) から 16x16 で読む。漢字 ROM がなければ HUD だけ
;  このファイルの文字列は build.ps1 で EUC-JP に直してからアセンブルする (漢字 = 80h 以上の 2 バイト)
; ###########################################################################

SK_FY       equ 194         ; いちばん下の帯
A_TX        equ 214         ; 接続端末: 端子板の左上
A_TY        equ 54
B_Y0        equ 30          ; 琥珀: 行の上
B_H         equ 160         ; 行の高さの合計
B_CX        equ 118         ; セルの左
B_GX1       equ 444         ; 縦のゲージ (RAM / VRAM)
B_GX2       equ 476
B_GY        equ 44
B_GH        equ 128

        macro SKJ s_a, s_b
        ld      a,(skin)
        dec     a
        jp      z,s_a
        jp      s_b
        endm

        macro KTEXT k_x, k_y, k_c, k_s
        call    ktext_i
        dw      k_x
        db      k_y, k_c
        db      k_s, 0
        endm

        macro FILLA f_x, f_y, f_w, f_h
        call    fill_a
        dw      f_x
        db      f_y
        dw      f_w
        db      f_h
        endm

; ---------------------------------------------------------------------------
;  漢字 ROM

; 漢字 ROM があるか (空白が 0 で、「亜」に点がある) -> (kj_ok)
kj_detect:
        ld      de,2121h
        call    kj_load
        call    .sum
        ret     nz
        ld      de,3021h
        call    kj_load
        call    .sum
        ret     z
        ld      a,1
        ld      (kj_ok),a
        ret
.sum:   ld      hl,kbuf
        ld      b,32
        xor     a
.s:     or      (hl)
        inc     hl
        djnz    .s
        or      a
        ret

; DE = JIS コード -> kbuf に 32 バイト (左上 8, 右上 8, 左下 8, 右下 8。bit7 = 左)
kj_load:
        ld      b,e
        ld      a,d
        sub     20h
        ld      c,a                     ; C = 区
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        ld      d,h
        ld      e,l                     ; x32
        add     hl,hl
        add     hl,de                   ; x96
        ld      a,b
        sub     20h
        ld      e,a
        ld      d,0
        add     hl,de                   ; + 点
        ld      a,c
        cp      16                      ; 漢字 (区 16 から) は 512 引く
        jr      c,.k
        dec     h
        dec     h
.k:     ld      a,l
        and     3Fh
        out     (0D8h),a
        add     hl,hl
        add     hl,hl
        ld      a,h
        out     (0D9h),a
        ld      hl,kbuf
        ld      bc,32 << 8 | 0D9h
        inir
        ret

; LMMC (透明) を始める: (tx), (ty), (k_w), (k_h)。A = 最初の点の色
px_start:
        push    af
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        ld      hl,(tx)
        out     (c),l
        out     (c),h
        ld      a,(ty)
        out     (c),a
        ld      a,(ypage)
        out     (c),a
        ld      hl,(k_w)
        out     (c),l
        out     (c),h
        ld      a,(k_h)
        out     (c),a
        xor     a
        out     (c),a
        pop     af
        out     (c),a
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
        ld      a,1
        ld      (px_first),a
        ret

; A = 次の点の色 (最初の点は px_start で渡してあるので飛ばす)
px_out:
        push    bc
        ld      b,a
        ld      a,(px_first)
        or      a
        jr      nz,.f
.w:     in      a,(99h)
        rlca
        jr      nc,.w
        ld      a,b
        out     (9Bh),a
        pop     bc
        ret
.f:     xor     a
        ld      (px_first),a
        ld      a,b
        pop     bc
        ret

px_end:
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ret

; kbuf の字を (tx), (ty) に (tcol) で描く。(kscl) = 1 / 2 倍
kj_put:
        ld      hl,kbuf                 ; 1 行 = 左右 2 バイトに並べ直す
        ld      de,krow
        call    .half
        ld      hl,kbuf + 16
        call    .half
        ld      a,(kscl)
        add     a,a
        add     a,a
        add     a,a
        add     a,a
        ld      (k_h),a
        ld      l,a
        ld      h,0
        ld      (k_w),hl
        ld      a,(krow)
        rlca
        ld      a,0
        jr      nc,.f
        ld      a,(tcol)
.f:     call    px_start
        ld      hl,krow
        ld      c,16
.r:     ld      a,(kscl)
        ld      (k_rep),a
.rr:    ld      d,(hl)
        inc     hl
        ld      e,(hl)
        dec     hl
        ld      b,16
.b:     sla     e
        rl      d
        ld      a,0
        jr      nc,.z
        ld      a,(tcol)
.z:     ld      (k_c),a
        call    px_out
        ld      a,(kscl)
        dec     a
        jr      z,.nn
        ld      a,(k_c)
        call    px_out
.nn:    djnz    .b
        ld      a,(k_rep)
        dec     a
        ld      (k_rep),a
        jr      nz,.rr
        inc     hl
        inc     hl
        dec     c
        jr      nz,.r
        jp      px_end
.half:  ld      b,8
.h:     ld      a,(hl)
        ld      (de),a
        inc     de
        push    hl
        ld      a,l
        add     a,8
        ld      l,a
        jr      nc,.h1
        inc     h
.h1:    ld      a,(hl)
        pop     hl
        ld      (de),a
        inc     de
        inc     hl
        djnz    .h
        ret

; HL = 文字列 (ASCII と EUC の漢字、0 終わり) を (tx), (ty) に (tcol) で。
; ASCII は 8x8 を 4 ライン下げて (漢字の高さの中ほど)。終わると HL は 0 を指す
kj_str:
        ld      a,(hl)
        or      a
        ret     z
        inc     hl
        push    hl
        cp      80h
        jr      c,.a
        and     7Fh
        ld      d,a
        ld      a,(hl)
        and     7Fh
        ld      e,a
        call    kj_load
        call    kj_put
        pop     hl
        inc     hl
        push    hl
        call    kj_cw
        jr      .adv
.a:     ld      c,a
        ld      a,(ty)
        ld      b,a
        add     a,4
        ld      (ty),a
        ld      a,c
        call    draw_char
        ld      a,b
        ld      (ty),a
        ld      a,8
.adv:   ld      hl,(tx)
        ld      e,a
        ld      d,0
        add     hl,de
        ld      (tx),hl
        pop     hl
        jr      kj_str

; A = 漢字 1 字の幅 (16 x kscl)
kj_cw:
        ld      a,(kscl)
        add     a,a
        add     a,a
        add     a,a
        add     a,a
        ret

; HL -> DE = 幅 (ドット)
kj_width:
        push    hl
        ld      de,0
.l:     ld      a,(hl)
        or      a
        jr      z,.e
        inc     hl
        cp      80h
        ld      a,8
        jr      c,.ad
        inc     hl
        call    kj_cw
.ad:    add     a,e
        ld      e,a
        jr      nc,.l
        inc     d
        jr      .l
.e:     pop     hl
        ret

; HL = 文字列を (tcx) の中央に
kj_strc:
        call    kj_width
        srl     d
        rr      e
        push    hl
        ld      hl,(tcx)
        or      a
        sbc     hl,de
        ld      (tx),hl
        pop     hl
        jp      kj_str

; call ktext_i / dw x / db y, 色 / db "文", 0  (等倍)
ktext_i:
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
        ld      a,1
        ld      (kscl),a
        call    kj_str
        inc     hl
        ex      (sp),hl
        ret

; A = 色 / call fill_a / dw x / db y / dw w / db h
fill_a:
        ld      (rcol),a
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
        ex      (sp),hl
        jp      vfill

; ---------------------------------------------------------------------------
;  小さな計算

; HL / DE -> HL = 商, DE = 余り
udiv:
        ld      a,h
        ld      c,l
        ld      hl,0
        ld      b,16
.l:     sla     c
        rla
        adc     hl,hl
        sbc     hl,de
        jr      nc,.s
        add     hl,de
        jr      .n
.s:     inc     c
.n:     djnz    .l
        ex      de,hl
        ld      h,a
        ld      l,c
        ret

; HL = A x E
mulae:
        ld      hl,0
        ld      d,0
        or      a
        ret     z
.l:     add     hl,de
        dec     a
        jr      nz,.l
        ret

; IX -> HL = 単位の番号
unit_idx:
        push    ix
        pop     hl
        ld      de,units
        or      a
        sbc     hl,de
        srl     h
        rr      l
        srl     h
        rr      l
        srl     h
        rr      l
        ret

; カートリッジ (スロット 1 / 2) の RAM があれば NZ
has_cart:
        ld      a,(ndev)
        or      a
        ret     z
        ld      b,a
        ld      hl,dev_id
.l:     ld      a,(hl)
        and     3
        dec     a
        cp      2
        jr      c,.y
        inc     hl
        djnz    .l
        xor     a
        ret
.y:     or      1
        ret

; 縞 (45 度): (sk_sx), (sk_sy), (sk_sw), (sk_sh) を (stripe_c) と背景で
stripes:
        ld      hl,(sk_sx)
        ld      (rx),hl
        ld      a,(sk_sy)
        ld      (ry),a
        ld      hl,(sk_sw)
        ld      (rw),hl
        ld      a,(sk_sh)
        ld      (rh),a
        ld      a,C_BG
        ld      (rcol),a
        call    vfill
        ld      a,(stripe_c)
        ld      (rcol),a
        ld      a,1
        ld      (rh),a
        xor     a
        ld      (st_l),a
.ln:    ld      a,(sk_sy)
        ld      b,a
        ld      a,(st_l)
        add     a,b
        ld      (ry),a
        call    .ph                     ; A = 最初の縞の始まり (0-15)
        cp      9
        jr      c,.np
        sub     8                       ; 左端の切れた縞
        ld      l,a
        ld      h,0
        ld      (rw),hl
        ld      hl,(sk_sx)
        ld      (rx),hl
        call    vfill
.np:    call    .ph
        ld      l,a
        ld      h,0
.sg:    ld      (st_i),hl
        ld      de,8
        add     hl,de
        ld      de,(sk_sw)
        or      a
        sbc     hl,de
        ld      hl,8
        jr      c,.w
        ld      hl,(sk_sw)
        ld      de,(st_i)
        or      a
        sbc     hl,de
.w:     ld      (rw),hl
        ld      hl,(sk_sx)
        ld      de,(st_i)
        add     hl,de
        ld      (rx),hl
        call    vfill
        ld      hl,(st_i)
        ld      de,16
        add     hl,de
        ld      de,(sk_sw)
        push    hl
        or      a
        sbc     hl,de
        pop     hl
        jr      c,.sg
        ld      hl,st_l
        inc     (hl)
        ld      a,(sk_sh)
        cp      (hl)
        jr      nz,.ln
        ret
.ph:    ld      a,(st_l)
        add     a,a
        neg
        and     15
        ret

; ---------------------------------------------------------------------------
;  HUD の処理から分かれる先

sk_draw_all:
        SKJ     a_draw, b_draw

sk_unit:                                ; A = 色 (そのまま渡す)
        ld      c,a
        ld      a,(skin)
        dec     a
        ld      a,c
        jp      z,a_unit
        jp      b_unit

sk_center_idle:
        SKJ     a_idle, b_idle

sk_center_pct:
        SKJ     a_pct, b_pct

sk_slots:
        ld      a,(skin)
        dec     a
        ret     z
        jp      b_slots

sk_resbox:
        SKJ     a_resbox, b_resbox

; 見出しの状態: HL = HUD の文 -> 段階 (0 待機, 1 接続, 4 完了)
sk_status:
        ld      a,4
        ld      de,s_done
        call    .cmp
        jr      z,.s
        ld      a,1
        ld      de,s_scan
        call    .cmp
        jr      z,.s
        xor     a
.s:     ld      (stage),a
        SKJ     a_stage, b_stage
.cmp:   ld      b,a
        ld      a,l
        cp      e
        ld      a,b
        ret     nz
        ld      a,h
        cp      d
        ld      a,b
        ret

; PASS の始め: 1-2 = 検査, 3 = 照合
sk_center_pass:
        ld      a,(pass)
        cp      3
        ld      a,2
        jr      c,.s
        inc     a
.s:     ld      (stage),a
        ld      a,(pass)                ; 2 回目からは端子を暗くして、調べたところから明かりをつけ直す
        cp      2
        call    nc,sk_dim
        ld      a,(skin)
        dec     a
        jr      nz,.b
        call    a_stage
        jp      a_pct
.b:     call    b_stage
        jp      b_pct

; いちばん下の帯: HL = HUD の文 (知っている文は日本語に), A = 色
sk_footer:
        push    hl
        push    af
        FILLR   0, SK_FY - 1, 512, 1, C_LINE
        FILLR   0, SK_FY, 512, 18, C_GRID
        pop     af
        pop     hl
        ld      (tcol),a
        ld      de,sk_fmap
        ld      b,3
.m:     ld      a,(de)
        inc     de
        cp      l
        jr      nz,.m2
        ld      a,(de)
        cp      h
        jr      nz,.m2
        inc     de
        ld      a,(de)
        ld      l,a
        inc     de
        ld      a,(de)
        ld      h,a
        jr      .go
.m2:    inc     de
        inc     de
        inc     de
        djnz    .m
.go:    ld      de,256
        ld      (tcx),de
        ld      a,SK_FY + 1
        ld      (ty),a
        ld      a,1
        ld      (kscl),a
        jp      kj_strc

; 本体と VDP の文字 (右上)
sk_machine:
        call    mach_str
        ld      hl,504
        ld      (tcx),hl
        ld      a,9
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,sbuf
        jp      draw_str_r

; 結果: 100% を見せてから大きな漢字で「異常なし」/「異常検知」を点滅
sk_result:
        call    center_pct
        ld      b,40
        call    wait_n
        ld      hl,(err_cnt)
        ld      a,h
        or      l
        ld      hl,k_pass
        ld      a,C_OK
        jr      z,.r
        ld      hl,k_fail
        ld      a,C_NG
.r:     ld      (res_kstr),hl
        ld      (res_col),a
        ld      a,1
        ld      (res_anim),a
        call    sk_resbox
        ld      b,4
.bl:    push    bc
        ld      a,(res_col)
        call    sk_resword
        ld      b,24
        call    wait_n
        ld      a,C_GRID
        call    sk_resword
        ld      b,8
        call    wait_n
        pop     bc
        djnz    .bl
        ld      a,(res_col)
        call    sk_resword
        ld      b,60
        call    wait_n
        xor     a
        ld      (res_anim),a
        ret

; A = 色。結果の語を (res_x), (res_y) に 2 倍で
sk_resword:
        ld      (tcol),a
        ld      hl,(res_x)
        ld      (tx),hl
        ld      a,(res_y)
        ld      (ty),a
        ld      a,2
        ld      (kscl),a
        ld      hl,(res_kstr)
        jp      kj_str

; ###########################################################################
;  スキン 1: 接続端末 (赤橙。斜めの端子板を 6 列に並べて配線する)

a_draw:
        FILLR   0, 0, 512, 212, C_BG
        FILLR   8, 4, 4, 18, C_ACC
        KTEXT   18, 5, C_ACC2, "記憶装置　接続検査"
        TEXT    170, 9, C_DIM, "CYBERMEM"
        ; 主記憶 (いつも点灯) と 増設 (カートリッジの RAM があれば点灯)
        FILLR   300, 4, 52, 18, C_ACC
        KTEXT   302, 5, C_BG, "主記憶"
        call    has_cart
        ld      a,C_ACC
        ld      b,C_BG
        jr      nz,.c
        ld      a,C_GRID
        ld      b,C_DIM
.c:     push    bc
        FILLA   356, 4, 36, 18
        pop     bc
        ld      a,b
        ld      (tcol),a
        ld      hl,358
        ld      (tx),hl
        ld      a,5
        ld      (ty),a
        ld      hl,k_zosetsu
        call    kj_str
        call    sk_machine
        FILLR   8, 24, 496, 1, C_LINE
        FILLR   8, 24, 120, 2, C_ACC
        ; 左: 総容量
        KTEXT   16, 30, C_DIM, "総容量"
        TEXT    68, 34, C_LINE, "TOTAL"
        ld      hl,100
        ld      (bm_cx),hl
        ld      a,48
        ld      (bm_y),a
        ld      hl,(total_kb)
        ld      de,s_kb
        ld      a,C_WHITE
        ld      c,C_ACC2
        call    big_mid
        call    sb_init
        ld      de,k_eizo
        call    sb_str
        ld      a,' '
        call    sb_ch
        ld      hl,(vram_kb)
        call    sb_dec
        ld      de,s_kb
        call    sb_str
        ld      hl,16
        ld      (tx),hl
        ld      a,74
        ld      (ty),a
        ld      a,C_OK
        ld      (tcol),a
        ld      hl,sbuf
        call    kj_str
        ; 段階と進行
        KTEXT   16, 96, C_DIM, "段階"
        TEXT    52, 100, C_LINE, "PHASE"
        call    a_stage
        call    a_idle
        ; 右: 接続端子
        KTEXT   212, 30, C_DIM, "接続端子"
        TEXT    280, 34, C_LINE, "TERMINAL"
        TEXT    408, 34, C_LINE, "1 PLATE=16KB"
        FILLR   208, 48, 296, 1, C_LINE
        FILLR   208, 48, 40, 2, C_ACC
        call    a_layout
        call    a_wires
        call    draw_units
        ld      hl,s_foot
        ld      a,C_WHITE
        jp      footer

; 段階の 5 つの箱 (今 = 明るい色, 済み = 線の色, これから = 方眼の色)
a_stage:
        ld      hl,16
        ld      (st_x),hl
        ld      de,k_stg
        ld      b,0
.l:     push    bc
        push    de
        ld      a,(stage)
        cp      b
        ld      c,C_BG
        ld      a,C_ACC
        jr      z,.c
        ld      c,C_ACC2
        ld      a,C_LINE
        jr      nc,.c
        ld      c,C_DIM
        ld      a,C_GRID
.c:     ld      (rcol),a
        ld      a,c
        ld      (tcol),a
        ld      hl,(st_x)
        ld      (rx),hl
        inc     hl
        ld      (tx),hl
        ld      a,114
        ld      (ry),a
        ld      a,116
        ld      (ty),a
        ld      hl,34
        ld      (rw),hl
        ld      a,20
        ld      (rh),a
        call    vfill
        ld      a,1
        ld      (kscl),a
        pop     hl
        push    hl
        call    kj_str
        pop     de
        ld      hl,5
        add     hl,de
        ex      de,hl
        ld      hl,(st_x)
        ld      bc,36
        add     hl,bc
        ld      (st_x),hl
        pop     bc
        inc     b
        ld      a,b
        cp      5
        jr      c,.l
        ret

; 進行の箱: A = 縞の色。中を消す
a_box:
        ld      (stripe_c),a
        FILLR   12, 146, 184, 38, C_BG
        ld      hl,12
        ld      (sk_sx),hl
        ld      hl,184
        ld      (sk_sw),hl
        ld      a,6
        ld      (sk_sh),a
        ld      a,140
        ld      (sk_sy),a
        call    stripes
        ld      a,184
        ld      (sk_sy),a
        jp      stripes

; 待っているとき: 進行 (テストのあとは結果をそのまま)
a_idle:
        ld      a,(test_end)
        or      a
        jr      nz,.res
        ld      a,C_WARN
        call    a_box
        KTEXT   18, 148, C_DIM, "進行"
        TEXT    18, 168, C_LINE, "PROG"
        jr      a_pct
.res:   call    a_resbox
        ld      a,(res_col)
        jp      sk_resword

a_pct:
        FILLR   60, 150, 134, 30, C_BG
        ld      hl,120
        ld      (bm_cx),hl
        ld      a,154
        ld      (bm_y),a
        ld      hl,(total_u)
        ld      a,h
        or      l
        call    nz,calc_pct
        ld      l,a
        ld      h,0
        ld      de,s_pct
        ld      a,C_WHITE
        ld      c,C_ACC2
        jp      big_mid

a_resbox:
        ld      hl,40
        ld      (res_x),hl
        ld      a,149
        ld      (res_y),a
        ld      a,(res_col)
        jp      a_box

; 端子板の大きさを単位の数で選ぶ
a_layout:
        ld      hl,a_tiers
.l:     ld      e,(hl)
        inc     hl
        ld      d,(hl)
        inc     hl
        push    hl
        ld      hl,(nunits)
        ex      de,hl
        or      a
        sbc     hl,de                   ; 入る数 - 単位の数
        pop     hl
        jr      nc,.ok
        ld      de,6
        add     hl,de
        ld      a,(hl)                  ; 次がなければこれで
        or      a
        jr      nz,.l
        ld      de,-6
        add     hl,de
.ok:    ld      de,a_rows
        ld      bc,6
        ldir
        ret

; 配線: 列ごとの縦の線 (回る色で流れる) と、端子板へのひげ
a_wires:
        ld      hl,0
        ld      (g_idx),hl
.l:     ld      hl,(g_idx)
        ld      de,(nunits)
        or      a
        sbc     hl,de
        ret     nc
        ld      hl,(g_idx)
        call    a_xy
        ; ひげ
        ld      hl,(pl_x)
        ld      de,-5
        add     hl,de
        ld      (rx),hl
        ld      a,(a_h)
        srl     a
        ld      b,a
        ld      a,(pl_y)
        add     a,b
        ld      (ry),a
        ld      a,b
        add     a,5
        ld      l,a
        ld      h,0
        ld      (rw),hl
        ld      a,1
        ld      (rh),a
        ld      a,C_LINE
        ld      (rcol),a
        call    vfill
        ; 縦の線: 端子板 1 枚分を 4 ラインずつの点線で
        ld      hl,(pl_x)
        ld      de,-5
        add     hl,de
        ld      (rx),hl
        ld      hl,1
        ld      (rw),hl
        ld      a,4
        ld      (rh),a
        ld      a,(pl_y)
        ld      (ry),a
        ld      a,(a_py)
        ld      c,a
.d:     ld      a,(ry)
        rrca
        rrca
        and     3
        add     a,C_ROT
        ld      (rcol),a
        push    bc
        call    vfill
        pop     bc
        ld      a,(ry)
        add     a,4
        ld      (ry),a
        ld      a,c
        sub     4
        ld      c,a
        jr      z,.n
        jr      nc,.d
.n:     ld      hl,(g_idx)
        inc     hl
        ld      (g_idx),hl
        jp      .l

; 単位の番号 HL -> (pl_x), (pl_y)
a_xy:
        ld      a,(a_rows)
        ld      e,a
        ld      d,0
        call    udiv                    ; HL = 列, DE = 行
        ld      a,e
        push    af
        ld      a,(a_px)
        ld      e,a
        ld      a,l
        call    mulae
        ld      de,A_TX
        add     hl,de
        ld      (pl_x),hl
        pop     af
        ld      e,a
        ld      a,(a_py)
        ld      d,a
        xor     a
        inc     e
.y:     dec     e
        jr      z,.y1
        add     a,d
        jr      .y
.y1:    add     a,A_TY
        ld      (pl_y),a
        ret

; IX = 単位, A = 色: 斜めの端子板 (">" の形) と番号
a_unit:
        ld      (pl_c),a
        call    unit_idx
        call    a_xy
        ld      a,(pl_c)
        ld      (rcol),a
        ld      a,(a_w)
        ld      l,a
        ld      h,0
        ld      (rw),hl
        ld      a,1
        ld      (rh),a
        ld      b,0
.r:     ld      a,(a_h)                 ; ずらし = min(r, h - 1 - r)
        dec     a
        sub     b
        cp      b
        jr      c,.o
        ld      a,b
.o:     ld      e,a
        ld      d,0
        ld      hl,(pl_x)
        add     hl,de
        ld      (rx),hl
        ld      a,(pl_y)
        add     a,b
        ld      (ry),a
        push    bc
        call    vfill
        pop     bc
        inc     b
        ld      a,(a_h)
        cp      b
        jr      nz,.r
        ld      a,(a_lab)
        or      a
        ret     z
        ; 番号 (装置の最初の板は "S23" のようにスロット)
        call    sb_init
        call    unit_idx
        ld      a,h
        or      l
        jr      z,.first
        ld      a,(ix+U_DEV)
        cp      (ix-UNITSZ+U_DEV)
        jr      nz,.first
.num:   call    unit_num
        jr      .put
.first: ld      a,(ix+U_DEV)
        inc     a
        jr      z,.num                  ; VRAM は V0 から
        ld      a,'S'
        call    sb_ch
        ld      a,(ix+U_ID)
        ld      b,a
        and     3
        add     a,'0'
        call    sb_ch
        ld      a,b
        bit     7,a
        jr      z,.put
        rrca
        rrca
        and     3
        add     a,'0'
        call    sb_ch
.put:   ld      hl,sbuf
        call    strlen
        ld      a,b
        cp      3
        ld      de,11
        jr      z,.x
        ld      de,15
.x:     ld      hl,(pl_x)
        add     hl,de
        ld      (tx),hl
        ld      a,(pl_y)
        add     a,3
        ld      (ty),a
        ld      a,C_BG
        ld      (tcol),a
        ld      hl,sbuf
        jp      draw_str

; 入る数, 行, 列の間, 行の間, 板の幅, 板の高さ, 番号を書くか
a_tiers:
        dw      48
        db      8, 48, 17, 38, 13, 1
        dw      204
        db      17, 24, 8, 17, 6, 0
        dw      432
        db      27, 18, 5, 14, 4, 0
        db      0

