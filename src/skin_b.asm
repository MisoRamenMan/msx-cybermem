; ###########################################################################
;  スキン 2: 琥珀色のセルと、外装の漢字の文字列。ページ 3 (C400h から) に置く
;  (ここは呼ばれないあいだにメモリテストがその場で退避して調べる。テスト中に実行するものは置かない)

b_draw:
        FILLR   0, 0, 512, 212, C_BG
        FILLR   8, 4, 4, 18, C_ACC
        KTEXT   18, 5, C_ACC2, "記憶装置　状態監視"
        TEXT    170, 9, C_DIM, "CYBERMEM"
        call    sk_machine
        FILLR   8, 24, 496, 1, C_LINE
        FILLR   8, 24, 120, 2, C_ACC
        call    b_stage
        ; 縦のゲージの枠
        ld      hl,B_GX1
        call    b_gframe
        ld      hl,B_GX2
        call    b_gframe
        TEXT    441, 176, C_DIM, "RAM"
        TEXT    469, 176, C_DIM, "VRAM"
        call    b_rows
        call    b_idle
        ld      hl,s_foot
        ld      a,C_WHITE
        jp      footer

; HL = ゲージの x: 枠と目盛り
b_gframe:
        push    hl
        dec     hl
        dec     hl
        ld      (rx),hl
        ld      a,B_GY - 2
        ld      (ry),a
        ld      hl,24
        ld      (rw),hl
        ld      a,B_GH + 4
        ld      (rh),a
        ld      a,C_LINE
        ld      (rcol),a
        call    vfill
        pop     hl
        push    hl
        dec     hl
        ld      (rx),hl
        ld      a,B_GY - 1
        ld      (ry),a
        ld      hl,22
        ld      (rw),hl
        ld      a,B_GH + 2
        ld      (rh),a
        ld      a,C_BG
        ld      (rcol),a
        call    vfill
        pop     hl                      ; 目盛り (16 ラインごと)
        ld      de,-6
        add     hl,de
        ld      (rx),hl
        ld      hl,3
        ld      (rw),hl
        ld      a,1
        ld      (rh),a
        ld      a,C_LINE
        ld      (rcol),a
        ld      a,B_GY
.t:     ld      (ry),a
        call    vfill
        ld      a,(ry)
        add     a,16
        cp      B_GY + B_GH + 1
        jr      c,.t
        ret

; HL = ゲージの x, A = 満ちた高さ (0-128), C = 色
b_gauge:
        ld      (rx),hl
        ld      (g_fill),a
        ld      a,c
        ld      (g_col),a
        ld      hl,20
        ld      (rw),hl
        ld      a,B_GY
        ld      (ry),a
        ld      a,(g_fill)
        ld      b,a
        ld      a,B_GH
        sub     b
        jr      z,.f
        ld      (rh),a
        ld      a,C_GRID
        ld      (rcol),a
        call    vfill
.f:     ld      a,(g_fill)
        or      a
        ret     z
        ld      (rh),a
        ld      b,a
        ld      a,B_GY + B_GH
        sub     b
        ld      (ry),a
        ld      a,(g_col)
        ld      (rcol),a
        jp      vfill

; 見出しの右の札 (待機中 / 検査中 / 完了) と PASS n/3
b_stage:
        ld      a,(stage)
        or      a
        ld      hl,k_taikichu
        ld      b,C_LINE
        ld      c,C_ACC2
        jr      z,.s
        cp      4
        ld      hl,k_kensachu
        ld      b,C_WARN
        ld      c,C_BG
        jr      nz,.s
        ld      hl,k_kanryo
        ld      a,(res_col)
        ld      b,a
.s:     push    hl
        push    bc
        FILLR   250, 4, 140, 18, C_BG
        pop     bc
        push    bc
        ld      a,b
        FILLA   252, 4, 56, 18
        pop     bc
        push    bc
        ld      a,b
        FILLA   250, 6, 60, 14
        pop     bc
        ld      a,c
        ld      (tcol),a
        ld      hl,280
        ld      (tcx),hl
        ld      a,5
        ld      (ty),a
        ld      a,1
        ld      (kscl),a
        pop     hl
        call    kj_strc
        ld      a,(stage)
        sub     2
        cp      2
        ret     nc                      ; 検査・照合のときだけ PASS n/3
        call    sb_init
        ld      de,s_pass
        call    sb_str
        ld      a,(pass)
        add     a,'0'
        call    sb_ch
        ld      de,s_of3
        call    sb_str
        ld      hl,318
        ld      (tx),hl
        ld      a,9
        ld      (ty),a
        ld      a,C_ACC2
        ld      (tcol),a
        ld      hl,sbuf
        jp      draw_str

; 待っているとき: ゲージを満たしておく (テストのあとは結果の色)
b_idle:
        FILLR   440, 30, 64, 8, C_BG
        ld      a,(test_end)
        or      a
        ld      c,C_LINE
        jr      z,.g
        ld      a,(res_col)
        ld      c,a
        TEXT    456, 30, C_ACC2, "100%"
.g:     push    bc
        ld      hl,B_GX1
        ld      a,B_GH
        call    b_gauge
        pop     bc
        ld      hl,B_GX2
        ld      a,B_GH
        jp      b_gauge

; テスト中: 全体の % と、この PASS の RAM / VRAM の進み
b_pct:
        FILLR   440, 30, 64, 8, C_BG
        call    sb_init
        ld      hl,(total_u)
        ld      a,h
        or      l
        call    nz,calc_pct
        ld      l,a
        ld      h,0
        call    sb_dec
        ld      a,'%'
        call    sb_ch
        ld      hl,472
        ld      (tcx),hl
        ld      a,30
        ld      (ty),a
        ld      a,C_ACC2
        ld      (tcol),a
        ld      hl,sbuf
        call    draw_str_c
        ; この PASS で済んだ数 = done - (pass - 1) x nunits (PASS 3 のあとは全部)
        ld      hl,(nunits)
        ld      a,(pass)
        cp      4
        jr      nc,.dp
        ld      hl,(done)
        ld      de,(nunits)
        dec     a
        jr      z,.dp
.sb:    or      a
        sbc     hl,de
        dec     a
        jr      nz,.sb
.dp:    push    hl
        ld      de,(nram)               ; RAM = min(済み, nram) x 128 / nram
        or      a
        sbc     hl,de
        jr      c,.lt
        ld      hl,0
.lt:    add     hl,de
        ld      a,d
        or      e
        ld      a,0
        jr      z,.r2
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl
        call    udiv
        ld      a,l
.r2:    ld      hl,B_GX1
        ld      c,C_ACC
        call    b_gauge
        pop     hl                      ; VRAM = (済み - nram) x 16
        ld      de,(nram)
        or      a
        sbc     hl,de
        ld      a,0
        jr      c,.v
        ld      a,l
        add     a,a
        add     a,a
        add     a,a
        add     a,a
.v:     ld      hl,B_GX2
        ld      c,C_OK
        jp      b_gauge

; テストのあと / 中断: 行を描き直す (結果の箱も消える)
b_slots:
        FILLR   0, 26, 432, SK_FY - 27, C_BG
        jp      b_rows

b_resbox:
        ld      hl,192
        ld      (res_x),hl
        ld      a,100
        ld      (res_y),a
        FILLR   104, 84, 304, 64, C_BG
        ld      a,(res_col)
        ld      (stripe_c),a
        ld      hl,104
        ld      (sk_sx),hl
        ld      hl,304
        ld      (sk_sw),hl
        ld      a,8
        ld      (sk_sh),a
        ld      a,84
        ld      (sk_sy),a
        call    stripes
        ld      a,140
        ld      (sk_sy),a
        call    stripes
        ld      a,(res_col)
        FILLA   104, 92, 2, 48
        ld      a,(res_col)
        FILLA   406, 92, 2, 48
        ret

; 行: 装置ごとに組を作り、セルの大きさを選んで、見出し・線・セルを描く
b_rows:
        call    b_groups
        ; 組が多ければ見出しを 1 行に (最低の高さ 16、ふだんは 26)
        ld      a,(ngrp)
        ld      e,a
        ld      a,30
        call    mulae
        ld      de,B_H + 1
        or      a
        sbc     hl,de
        ld      a,26
        jr      c,.mh
        ld      a,16
.mh:    ld      (b_minh),a
        ; セルの大きさ: 全部が B_H に入る最初のもの
        ld      hl,b_tiers
.tl:    ld      (b_tier),hl
        call    b_total
        ld      de,B_H + 1
        or      a
        sbc     hl,de
        jr      c,.td
        ld      hl,(b_tier)
        ld      de,4
        add     hl,de
        ld      a,(hl)                  ; 四角の数
        inc     hl
        add     a,a
        add     a,a
        ld      e,a
        ld      d,0
        add     hl,de
        ld      a,(hl)
        or      a
        jr      nz,.tl
.td:    ; 組ごとに見出しと線
        ld      a,B_Y0
        ld      (g_y),a
        xor     a
        ld      (g_cur),a
.gl:    ld      a,(g_cur)
        ld      hl,ngrp
        cp      (hl)
        jr      nc,.units
        ld      e,a
        ld      d,0
        ld      hl,grp_y
        add     hl,de
        ld      a,(g_y)
        ld      (hl),a
        call    b_label
        call    b_traces
        ld      a,(g_cur)
        call    b_gh
        ld      b,a
        ld      a,(g_y)
        add     a,b
        ld      (g_y),a
        ld      hl,g_cur
        inc     (hl)
        jr      .gl
.units: jp      draw_units

; 単位を組に分ける (U_DEV が変わるところで。8 組まで)
b_groups:
        xor     a
        ld      (ngrp),a
        ld      hl,grp_cnt
        ld      b,16
.z:     ld      (hl),a
        inc     hl
        djnz    .z
        ld      a,0FEh
        ld      (g_last),a
        ld      ix,units
        ld      hl,0
        ld      (g_idx),hl
.l:     ld      hl,(g_idx)
        ld      de,(nunits)
        or      a
        sbc     hl,de
        ret     nc
        ld      a,(ix+U_DEV)
        ld      hl,g_last
        cp      (hl)
        jr      z,.c
        ld      a,(ngrp)
        cp      8
        jr      nc,.c
        ld      a,(ix+U_DEV)
        ld      (hl),a
        ld      a,(ngrp)
        ld      e,a
        ld      d,0
        ld      hl,grp_dev
        add     hl,de
        ld      a,(ix+U_DEV)
        ld      (hl),a
        ld      hl,grp_first
        add     hl,de
        add     hl,de
        ld      bc,(g_idx)
        ld      (hl),c
        inc     hl
        ld      (hl),b
        ld      hl,ngrp
        inc     (hl)
.c:     ld      a,(ngrp)
        dec     a
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,grp_cnt
        add     hl,de
        inc     (hl)
        jr      nz,.c2
        inc     hl
        inc     (hl)
.c2:    ld      de,UNITSZ
        add     ix,de
        ld      hl,(g_idx)
        inc     hl
        ld      (g_idx),hl
        jr      .l

; HL = 全部の組の高さ (b_tier のセルで)
b_total:
        ld      hl,0
        ld      a,(ngrp)
        or      a
        ret     z
        ld      b,a
        ld      c,0
.l:     push    bc
        push    hl
        ld      a,c
        call    b_gh
        pop     hl
        ld      e,a
        ld      d,0
        add     hl,de
        pop     bc
        inc     c
        djnz    .l
        ret

; A = 組 -> A = その組の行数 (セルの段の数)
b_lines:
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,grp_cnt
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      hl,(b_tier)
        inc     hl
        inc     hl
        ld      a,(hl)                  ; 1 段のセルの数
        dec     a
        ld      l,a
        ld      h,0
        add     hl,de
        ld      e,a
        inc     e
        ld      d,0
        call    udiv
        ld      a,l
        ret

; A = 組 -> A = 高さ = max(段 x 段の間, 最低) + 4
b_gh:
        call    b_lines
        ld      hl,(b_tier)
        inc     hl
        ld      e,(hl)
        call    mulae
        ld      a,(b_minh)
        ld      b,a
        ld      a,h
        or      a
        jr      nz,.big
        ld      a,l
        cp      b
        jr      nc,.r
        ld      a,b
.r:     add     a,4
        ret
.big:   ld      a,200
        ret

; 組 (g_cur) の見出し: 増設 / 主記憶 / 映像 とスロット・KB
b_label:
        ld      a,(g_cur)
        ld      e,a
        ld      d,0
        ld      hl,grp_dev
        add     hl,de
        ld      a,(hl)
        ld      (g_dev),a
        ld      hl,16
        ld      (tx),hl
        ld      a,(g_y)
        ld      (ty),a
        ld      a,C_ACC2
        ld      (tcol),a
        ld      a,1
        ld      (kscl),a
        ld      a,(g_dev)
        cp      0FFh
        ld      hl,k_eizo
        jr      z,.k
        ld      e,a
        ld      d,0
        ld      hl,dev_id
        add     hl,de
        ld      a,(hl)
        ld      (g_id),a
        and     3
        dec     a
        cp      2
        ld      hl,k_zosetsu
        jr      c,.k
        ld      hl,k_shuki
.k:     call    kj_str
        ; スロット (VRAM ならなし)
        ld      a,(g_dev)
        cp      0FFh
        jr      z,.kb
        call    sb_init
        ld      a,(g_id)
        call    sb_slot
        ld      hl,68
        ld      (tx),hl
        ld      a,(g_y)
        add     a,4
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,sbuf
        call    draw_str
.kb:    ld      a,(b_minh)              ; 2 行目: 512KB (ERR)
        cp      26
        ret     c
        call    sb_init
        ld      a,(g_dev)
        cp      0FFh
        jr      nz,.d
        ld      hl,(vram_kb)
        ld      a,(vram_err)
        jr      .d2
.d:     ld      e,a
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
.d2:    ld      (g_err),a
        call    sb_dec
        ld      de,s_kb
        call    sb_str
        ld      hl,16
        ld      (tx),hl
        ld      a,(g_y)
        add     a,18
        ld      (ty),a
        ld      a,C_DIM
        ld      (tcol),a
        ld      hl,sbuf
        call    draw_str
        ld      a,(g_err)
        or      a
        ret     z
        ld      hl,(tx)
        ld      de,8
        add     hl,de
        ld      (tx),hl
        ld      a,C_NG
        ld      (tcol),a
        ld      hl,s_errw
        jp      draw_str

; 組 (g_cur) の回路の線: 段ごとに横の線 (回る色の点線) と、左の縦の線
b_traces:
        ld      a,(g_cur)
        call    b_lines
        ld      (g_lines),a
        ld      hl,(b_tier)
        ld      a,(hl)
        ld      (g_px),a
        inc     hl
        ld      a,(hl)
        ld      (g_py),a
        inc     hl
        ld      a,(hl)
        ld      (g_pl),a
        inc     hl
        ld      a,(hl)
        ld      (g_tdy),a
        ; 段の数の分のセルの数 (最後の段は残り)
        ld      a,(g_cur)
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,grp_cnt
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      (g_left),de
        ld      a,(g_y)
        add     a,3
        ld      (g_ly),a
        ; 縦の線 (見出しの右)
        ld      hl,104
        ld      (rx),hl
        ld      hl,2
        ld      (rw),hl
        ld      a,(g_tdy)
        ld      b,a
        ld      a,(g_ly)
        add     a,b
        ld      (ry),a
        ld      a,(g_lines)
        dec     a
        ld      e,a
        ld      a,(g_py)
        call    mulae
        inc     l
        ld      a,l
        ld      (rh),a
        ld      a,C_LINE
        ld      (rcol),a
        call    vfill
        ld      hl,98                   ; 見出しからの端子
        ld      (rx),hl
        ld      hl,6
        ld      (rw),hl
        ld      a,(ry)
        dec     a
        ld      (ry),a
        ld      a,3
        ld      (rh),a
        ld      a,C_ACC
        ld      (rcol),a
        call    vfill
        ; 段ごとの横の線
        ld      a,1
        ld      (rh),a
        xor     a
        ld      (g_k),a
.k:     ld      a,(g_k)
        ld      hl,g_lines
        cp      (hl)
        ret     nc
        ld      hl,(g_left)             ; この段のセルの数 = min(残り, 1 段の数)
        ld      a,(g_pl)
        ld      e,a
        ld      d,0
        or      a
        sbc     hl,de
        jr      nc,.full
        ld      a,(g_left)
        ld      hl,0
.full:  ld      (g_left),hl
        ld      (g_n),a
        ld      a,(g_py)
        ld      e,a
        ld      a,(g_k)
        call    mulae
        ld      a,(g_ly)
        add     a,l
        ld      b,a
        ld      a,(g_tdy)
        add     a,b
        ld      (ry),a
        ld      a,(g_px)
        ld      e,a
        ld      a,(g_n)
        call    mulae
        ld      de,B_CX - 4
        add     hl,de
        ld      (g_end),hl
        ld      hl,104
        ld      (rx),hl
        ld      hl,6
        ld      (rw),hl
        ld      c,0
.d:     ld      a,c
        and     3
        add     a,C_ROT
        ld      (rcol),a
        push    bc
        call    vfill
        pop     bc
        inc     c
        ld      hl,(rx)
        ld      de,6
        add     hl,de
        ld      (rx),hl
        ld      de,(g_end)
        or      a
        sbc     hl,de
        jr      c,.d
        ld      hl,g_k
        inc     (hl)
        jr      .k

; IX = 単位, A = 色: 丸いセル
b_unit:
        ld      (pl_c),a
        call    unit_idx
        ld      (g_idx),hl
        ld      c,0                     ; 組 = grp_first <= 番号 の最後
        ld      b,1
.f:     ld      a,b
        ld      hl,ngrp
        cp      (hl)
        jr      nc,.fd
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,grp_first
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      hl,(g_idx)
        or      a
        sbc     hl,de
        jr      c,.fd
        ld      c,b
        inc     b
        jr      .f
.fd:    ld      a,c
        ld      (g_cur2),a
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,grp_first
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      hl,(g_idx)
        or      a
        sbc     hl,de                   ; 組の中の番号
        push    hl
        ld      hl,(b_tier)
        inc     hl
        inc     hl
        ld      e,(hl)
        ld      d,0
        pop     hl
        call    udiv                    ; HL = 段, DE = 列
        ld      a,l
        ld      (g_ln),a
        ld      a,e
        ld      hl,(b_tier)
        ld      e,(hl)
        call    mulae
        ld      de,B_CX
        add     hl,de
        ld      (pl_x),hl
        ld      hl,(b_tier)
        inc     hl
        ld      e,(hl)
        ld      a,(g_ln)
        call    mulae
        ld      a,(g_cur2)
        ld      e,a
        ld      d,0
        push    hl
        ld      hl,grp_y
        add     hl,de
        ld      a,(hl)
        pop     hl
        add     a,l
        add     a,3
        ld      (pl_y),a
        ld      a,(pl_c)
        ld      (rcol),a
        ld      hl,(b_tier)
        ld      de,4
        add     hl,de
        ld      b,(hl)
        inc     hl
.r:     push    bc
        ld      e,(hl)
        inc     hl
        ld      d,0
        push    hl
        ld      hl,(pl_x)
        add     hl,de
        ld      (rx),hl
        pop     hl
        ld      a,(pl_y)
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
        djnz    .r
        ; いちばん大きいセルには番号 (暗いセルでは線の色でうっすら)
        ld      hl,(b_tier)
        ld      de,b_tiers
        or      a
        sbc     hl,de
        ret     nz
        call    sb_init
        call    unit_num
        ld      a,(pl_c)
        cp      C_OFF
        ld      a,C_LINE
        jr      z,.tc
        ld      a,C_BG
.tc:    ld      (tcol),a
        ld      hl,(pl_x)
        inc     hl
        inc     hl
        ld      (tx),hl
        ld      a,(pl_y)
        add     a,7
        ld      (ty),a
        ld      hl,sbuf
        jp      draw_str

; ###########################################################################
;  データ (スキン)

b_tiers:    ; 列の間, 段の間, 1 段の数, 線の y, 四角の数, 四角 (dx, dy, w, h)...
        db      24, 25, 12, 10, 6       ; 縦長の札 (左上と右下を斜めに落とす)
        db      3, 0, 15, 1,  1, 1, 18, 2,  0, 3, 20, 15,  0, 18, 18, 1,  0, 19, 16, 1,  1, 20, 13, 1
        db      19, 14, 16, 5, 5
        db      2, 0, 11, 1,  1, 1, 13, 1,  0, 2, 15, 6,  1, 8, 13, 1,  2, 9, 11, 1
        db      10, 8, 30, 3, 3
        db      1, 0, 6, 1,  0, 1, 8, 4,  1, 5, 6, 1
        db      6, 5, 50, 2, 1
        db      0, 0, 4, 4
        db      0

sk_fmap:    dw s_foot, k_foot, s_foot_test, k_foot_test, s_noerr, k_noerr

k_foot:     db "[SPACE]検査開始　[C]配色　[S]外装　[ESC]終了", 0
k_foot_test: db "検査中　　[ESC]中断", 0
k_noerr:    db "全記憶装置　異常なし", 0
k_pass:     db "異常なし", 0
k_fail:     db "異常検知", 0
k_zosetsu:  db "増設", 0
k_shuki:    db "主記憶", 0
k_eizo:     db "映像", 0
k_stg:      db "待機", 0, "接続", 0, "検査", 0, "照合", 0, "完了", 0
k_taikichu: db "待機中", 0
k_kensachu: db "検査中", 0
k_kanryo:   db "完了", 0

; ---------------------------------------------------------------------------
;  (両方の外装で使う。テスト中は単位と単位のあいだにだけ呼ぶ)

; IX = 単位 -> sbuf に番号を足す (マッパー = セグメント 2 桁, 普通の RAM = P0-P3, VRAM = V0-V7)
unit_num:
        ld      a,(ix+U_KIND)
        and     7Fh
        cp      U_MAP
        jr      z,.seg
        cp      U_SKIP
        jr      z,.skip
        cp      U_VRAM
        ld      a,'V'
        jr      z,.pc
        ld      a,'P'
.pc:    call    sb_ch
        ld      a,(ix+U_ARG)
        add     a,'0'
        jp      sb_ch
.seg:   ld      a,(ix+U_ARG)
        jp      sb_hex2
.skip:  ld      a,'-'
        call    sb_ch
        jp      sb_ch

; 全部の単位を暗く描き直す (誤りのあったところは赤、調べないところは線の色のまま)
sk_dim:
        ld      ix,units
        ld      bc,(nunits)
.l:     ld      a,b
        or      c
        ret     z
        push    bc
        ld      a,(ix+U_STAT)
        cp      ST_NG
        ld      a,C_NG
        jr      z,.d
        ld      a,(ix+U_STAT)
        cp      ST_SKIP
        ld      a,C_LINE
        jr      z,.d
        ld      a,C_OFF
.d:     call    sk_unit
        ld      de,UNITSZ
        add     ix,de
        pop     bc
        dec     bc
        jr      .l
