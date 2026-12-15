// CYBERMEM.BIN を Z80 エミュレータで動かして確認する。
//  - スロット (拡張スロット)、メモリマッパー (ポート FCh-FFh)、VDP (SCREEN 7 の LMMV / LMMC / LINE、CPU からの VRAM の読み書き) を模擬
//  - 本体: "mapper" = HB-F1XV + SD Mapper 風 (3-0 に 64KB マッパー、2-3 に 512KB マッパー。2-3 のセグメント 12 の +0A3F はビット 3 が 1 のまま壊れている)
//          "plain"  = マッパーのない 64KB (3-0)
//  - 起動 -> SPACE でテスト -> 終わったら C で配色 -> ESC で BASIC に戻る。途中の画面を PNG に描き出す
//  usage: Emu.exe <CYBERMEM.BIN> <出力フォルダ> <mapper|plain>
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Text;

abstract class Dev { public abstract byte Read(int a); public abstract void Write(int a, byte v); }
class Empty : Dev { public override byte Read(int a) { return 0xFF; } public override void Write(int a, byte v) { } }
class Rom : Dev
{
    public byte[] D = new byte[65536];
    public Rom() { for (int i = 0; i < D.Length; i++) D[i] = 0xFF; }
    public void Fill(int from, int len, int seed) { var r = new Random(seed); for (int i = 0; i < len; i++) D[from + i] = (byte)r.Next(0, 255); }
    public override byte Read(int a) { return D[a]; }
    public override void Write(int a, byte v) { }
}
class Plain : Dev
{
    public byte[] D = new byte[65536];
    public override byte Read(int a) { return D[a]; }
    public override void Write(int a, byte v) { D[a] = v; }
}
class Mapper : Dev
{
    public static byte[] Reg = { 3, 2, 1, 0 };
    public byte[] D; public int N; public int FaultAt = -1; public byte FaultOr;
    public Mapper(int segs, int seed) { N = segs; D = new byte[segs * 16384]; new Random(seed).NextBytes(D); }
    public int Off(int a) { return ((Reg[a >> 14] & (N - 1)) << 14) | (a & 0x3FFF); }
    public override byte Read(int a) { int o = Off(a); byte v = D[o]; if (o == FaultAt) v |= FaultOr; return v; }
    public override void Write(int a, byte v) { D[Off(a)] = v; }
}

public static class Emu
{
    static Z80 cpu = new Z80();
    static Dev[,] slots = new Dev[4, 4];
    static bool[] exp = new bool[4];
    static byte a8;
    static byte[] sub = new byte[4];
    static Rom bios;
    static Mapper mainMap, sdMap;
    static Plain plain;
    static bool mapperCfg;
    static bool passCfg, fmCfg = true;
    static bool sofaCfg;
    static int dispRegWrites, dispRegAtIdle = -1;
    static byte[] psgReg = new byte[16], opll = new byte[64]; static int psgSel, opllSel, psgVolMax, fmKeyOns;

    static byte[] vram = new byte[0x20000];
    static int vptr, latch = -1;
    static byte[] vreg = new byte[64];
    static byte[] palReg = new byte[32];
    static int palPtr;
    static byte ppiC;
    static byte[] keys = new byte[11];
    static bool frameFlag;
    static long nextFrame;
    static int frame;
    const int FrameCycles = 24000;
    static int chgmodLast = -1, chgmodCount;
    static StringBuilder chput = new StringBuilder();
    const ushort Sentinel = 0xFFFE;
    static int failures;
    // 漢字 ROM (JIS 第 1 水準)。中身は Windows の MS ゴシックで 16x16 を作る
    static bool kanjiRom = true;
    static int kjAddr, kjIdx;
    static Dictionary<int, byte[]> kjCache = new Dictionary<int, byte[]>();
    static int wantSkin, skinPressed, skinFrame;

    static void Check(bool ok, string what)
    {
        Console.WriteLine((ok ? "  ok   " : "  FAIL ") + what);
        if (!ok) failures++;
    }

    static Dev DevFor(int page)
    {
        int p = (a8 >> (page * 2)) & 3;
        int s = exp[p] ? (sub[p] >> (page * 2)) & 3 : 0;
        return slots[p, s];
    }
    static byte Read(int a)
    {
        if (a == 0xFFFF) { int p = a8 >> 6; if (exp[p]) return (byte)~sub[p]; }
        return DevFor(a >> 14).Read(a);
    }
    static void Write(int a, byte v)
    {
        if (a == 0xFFFF) { int p = a8 >> 6; if (exp[p]) { sub[p] = v; return; } }
        DevFor(a >> 14).Write(a, v);
    }
    static Dev SlotDev(int id) { int p = id & 3; int s = (id & 0x80) != 0 ? (id >> 2) & 3 : 0; return slots[p, s]; }
    static int Peek16(int a) { return Read(a) | Read(a + 1) << 8; }

    public static int Main(string[] args)
    {
        byte[] bin = File.ReadAllBytes(args[0]);
        string outDir = args[1];
        string cfg = args.Length < 3 ? "mapper" : args[2];
        mapperCfg = cfg == "mapper";
        sofaCfg = cfg == "sofarun";          // FS-A1MK2 + SofaRun: 本体 RAM 64KB は 3-0、システムのページ 2/3 は 2-3 のマッパー
        passCfg = cfg.StartsWith("pass") || sofaCfg;     // pass = 壊れたところのない 64KB 機 (FM なし)、passfm = FM あり
        fmCfg = cfg != "pass" && !sofaCfg;
        vramFault = cfg == "plain";     // マッパーのない本体では VRAM を 1 か所壊しておく
        if (args.Length >= 4 && args[3].StartsWith("skin=")) wantSkin = int.Parse(args[3].Substring(5));
        kanjiRom = cfg != "plain";      // マッパーのない本体は漢字 ROM もなし (S を押しても HUD のまま)
        psgReg[7] = 0xB8;
        string sfx = (mapperCfg ? "" : "-" + cfg) + (wantSkin > 0 && kanjiRom ? "-skin" + wantSkin : "");
        int start = bin[1] | bin[2] << 8, end = bin[3] | bin[4] << 8, exec = bin[5] | bin[6] << 8;
        Console.WriteLine("CYBERMEM.BIN: {0:X4}-{1:X4} exec {2:X4} ({3} bytes), machine = {4}", start, end, exec, bin.Length - 7, cfg);

        // ---- 本体を組み立てる
        for (int p = 0; p < 4; p++) for (int s = 0; s < 4; s++) slots[p, s] = new Empty();
        bios = new Rom(); bios.Fill(0x0100, 0x7F00, 1);
        bios.D[0x0004] = 0xBF; bios.D[0x0005] = 0x1B; bios.D[0x002D] = 2; MakeFont(0x1BBF);
        slots[0, 0] = bios;
        var rom1 = new Rom(); rom1.Fill(0x4000, 0x8000, 2); rom1.D[0x4000] = (byte)'A'; rom1.D[0x4001] = (byte)'B';
        slots[1, 0] = rom1;
        exp[3] = true;
        var subrom = new Rom(); subrom.Fill(0, 0x4000, 3); slots[3, 1] = subrom;
        var disk = new Rom(); disk.Fill(0x4000, 0x4000, 4); disk.D[0x4000] = (byte)'A'; disk.D[0x4001] = (byte)'B'; slots[3, 2] = disk;
        var fm = new Rom(); fm.Fill(0x4000, 0x4000, 5); fm.D[0x4000] = (byte)'A'; fm.D[0x4001] = (byte)'B';
        for (int i = 0; i < 8; i++) fm.D[0x4018 + i] = (byte)"APRLOPLL"[i];
        if (fmCfg) slots[3, 3] = fm;
        if (mapperCfg)
        {
            mainMap = new Mapper(4, 10); slots[3, 0] = mainMap;
            exp[2] = true;
            var sdrom = new Rom(); sdrom.Fill(0x4000, 0x8000, 6); sdrom.D[0x4000] = (byte)'A'; sdrom.D[0x4001] = (byte)'B'; slots[2, 1] = sdrom;
            sdMap = new Mapper(32, 11); slots[2, 3] = sdMap;
            sdMap.FaultAt = 12 << 14 | 0x0A3F; sdMap.FaultOr = 0x08;
        }
        else if (sofaCfg)
        {
            plain = new Plain(); new Random(12).NextBytes(plain.D); slots[3, 0] = plain;
            exp[2] = true;
            var sdrom = new Rom(); sdrom.Fill(0x4000, 0x8000, 6); sdrom.D[0x4000] = (byte)'A'; sdrom.D[0x4001] = (byte)'B'; slots[2, 1] = sdrom;
            sdMap = new Mapper(32, 11); slots[2, 3] = sdMap;
            sub[2] = 0xF0;
        }
        else
        {
            plain = new Plain(); new Random(12).NextBytes(plain.D); slots[3, 0] = plain;
        }
        a8 = (byte)(sofaCfg ? 0xA0 : 0xF0);                  // ページ 0/1 = 0 (BIOS/BASIC), 2/3 = 3-0 (RAM)
        cpu.ReadHook = Read; cpu.WriteHook = Write;
        cpu.In = In; cpu.Out = Out; cpu.Trap = Bios;
        for (int i = 0; i < bin.Length - 7; i++) Write(start + i, bin[7 + i]);
        // システムの変数
        byte[] exptbl = { 0x00, 0x00, (byte)(mapperCfg || sofaCfg ? 0x80 : 0x00), 0x80 };
        for (int i = 0; i < 4; i++) { Write(0xFCC1 + i, exptbl[i]); Write(0xFCC5 + i, 0); }
        if (sofaCfg) Write(0xFCC5 + 2, sub[2]);
        byte ramad = (byte)(sofaCfg ? 0x8E : 0x83); Write(0xF343, ramad); Write(0xF344, ramad);
        Write(0xFAF8, 0x87);        // SUB-ROM = 3-1
        Write(0xFAFC, 0x04);        // VRAM 128KB
        Write(0xFB20, 0x00);        // EXTBIO なし
        Write(0xFB21, 2); Write(0xFB22, 0x8B); for (int i = 2; i < 8; i++) Write(0xFB21 + i, 0);
        Write(0xFCAF, 0);           // SCRMOD
        Write(0xFFE7, 0x08); Write(0xFFE8, 0x02);
        cpu.SP = 0xF000;
        cpu.Push(Sentinel);
        cpu.PC = (ushort)exec;

        int idle = Sym("wait_frame");
        int state = wantSkin > 0 ? 10 : 0, stateFrame = 0;
        byte[] before = null;
        bool shotTest = false, shotTest2 = false;
       
        long steps = 0;
        int lastFrame = -1;
        int pal4BeforeTheme = -1;
        int passFrame = -1;
        var prof = new Dictionary<int, int>();
        while (cpu.PC != Sentinel)
        {
            cpu.Step();
            if (state == 2 && (steps % 61) == 0) { int pc0 = cpu.PC; int c0; prof.TryGetValue(pc0, out c0); prof[pc0] = c0 + 1; }
            if (cpu.Cycles >= nextFrame) { nextFrame += FrameCycles; frame++; frameFlag = true; }
            if (++steps > 900000000) { Console.WriteLine("timeout PC=" + cpu.PC.ToString("X4") + " state " + state); return 1; }
            if (frame == lastFrame) continue;
            lastFrame = frame;
            bool atIdle = cpu.PC >= idle && cpu.PC < idle + 5;      // wait_frame は待ち受けの画面からしか呼ばない
            switch (state)
            {
                case 10:    // 外装を選ぶ (待ち受けに来るたびに S を押す)
                    if (atIdle)
                    {
                        if (skinPressed == wantSkin)
                        {
                            int sk = Read(Sym("skin"));
                            if (kanjiRom) Check(sk == wantSkin, "S で外装が変わる (" + sk + ")");
                            else Check(sk == 0 && Read(Sym("kj_ok")) == 0, "漢字 ROM がなければ S を押しても HUD のまま");
                            state = 0;
                        }
                        else { keys[5] |= 1; skinFrame = frame; skinPressed++; state = 11; }
                    }
                    break;
                case 11:
                    if (frame - skinFrame == 4) keys[5] &= 0xFE;
                    if (frame - skinFrame == 6) state = 10;
                    break;
                case 0:     // 起動して待っているところ
                    if (cpu.PC == idle || atIdle)
                    {
                        Render(Path.Combine(outDir, "preview-ready" + sfx + ".png"));
                        ReportDetect();
                        before = Snapshot();
                        dispRegAtIdle = dispRegWrites;
                        state = 1; stateFrame = frame;
                    }
                    break;
                case 1:
                    if (frame - stateFrame == 5) keys[8] |= 1;          // SPACE
                    if (frame - stateFrame == 9) { keys[8] &= 0xFE; state = 2; }
                    break;
                case 2:     // テスト中
                    {
                        int done = Peek16(Sym("done")), total = Peek16(Sym("total_u"));
                        if (!shotTest && total > 0 && done * 100 / total >= 30) { shotTest = true; Render(Path.Combine(outDir, "preview-test" + sfx + ".png")); }
                        if (!shotTest2 && total > 0 && done * 100 / total >= 45) { shotTest2 = true; Render(Path.Combine(outDir, "preview-test2" + sfx + ".png")); }
                        if (Read(Sym("res_anim")) == 1)
                        {
                            if (passFrame < 0) passFrame = frame;
                            if (frame - passFrame == 12) Render(Path.Combine(outDir, "preview-pass" + sfx + ".png"));
                        }
                        if (Read(Sym("test_end")) == 1 && atIdle)
                        {
                            Render(Path.Combine(outDir, "preview-done" + sfx + ".png"));
                            Console.WriteLine("test time: " + (frame - stateFrame) + " frames (" + ((frame - stateFrame) / 60.0).ToString("F1") + " s)");
                            Check(passFrame >= 0 && frame - passFrame >= 150, "終わったら PASS / FAIL を出して間をおく (" + (passFrame < 0 ? -1 : frame - passFrame) + " フレーム)");
                            Check(visWrites == 0, "VRAM テスト中も表示中の画面には書かない (" + visWrites + " バイト)");
                            Check((vreg[2] & 0x20) == 0, "テストのあとはページ 0 を表示");
                            { int nz = 0; for (int a = 0xD400; a < 0x20000; a++) if (vram[a] != 0) nz++; Check(nz == 0, "テストのあとは画面の外の VRAM を 0 に戻す (0 でない " + nz + " バイト)"); }
                            CheckResults(before);
                            Check(dispRegWrites == dispRegAtIdle, "テスト中は表示の位置・同期の VDP レジスタ (R#9, R#18, R#23) を書かない (" + (dispRegWrites - dispRegAtIdle) + " 回)");
                            if (Environment.GetEnvironmentVariable("PROF") == "1") { var labs = new List<KeyValuePair<int,string>>(); foreach (var kv in syms) if (!kv.Key.Contains(".") && kv.Value >= 0x8800 && kv.Value < 0xD000) labs.Add(new KeyValuePair<int,string>(kv.Value, kv.Key)); labs.Sort((x, y) => x.Key.CompareTo(y.Key)); var tot = new Dictionary<string,int>(); int all = 0; foreach (var kv in prof) { string nm = kv.Key < 0x8800 ? "BIOS/other" : "?"; foreach (var l in labs) { if (l.Key <= kv.Key) nm = l.Value; else break; } int t0; tot.TryGetValue(nm, out t0); tot[nm] = t0 + kv.Value; all += kv.Value; } var lst = new List<KeyValuePair<string,int>>(tot); lst.Sort((x, y) => y.Value.CompareTo(x.Value)); for (int i = 0; i < Math.Min(14, lst.Count); i++) Console.WriteLine(string.Format("  prof {0,-14} {1,5:F1}%", lst[i].Key, lst[i].Value * 100.0 / all)); }
                            pal4BeforeTheme = PalRgb(4);
                            state = 3; stateFrame = frame;
                        }
                        break;
                    }
                case 3:
                    if (frame - stateFrame == 5) keys[3] |= 1;          // C
                    if (frame - stateFrame == 9) keys[3] &= 0xFE;
                    if (frame - stateFrame == 20)
                    {
                        Check(PalRgb(4) != pal4BeforeTheme, "C で配色が変わる (パレット 4: " + pal4BeforeTheme.ToString("X3") + " -> " + PalRgb(4).ToString("X3") + ")");
                        Render(Path.Combine(outDir, "preview-cyan" + sfx + ".png"));
                        keys[7] |= 4;                                   // ESC
                    }
                    if (frame - stateFrame == 30) { keys[7] &= 0xFB; state = 4; }
                    break;
                case 4:
                    if (frame - stateFrame > 400) { Console.WriteLine("did not exit"); return 1; }
                    break;
            }
        }
        Console.WriteLine("exited at frame {0} ({1} steps)", frame, steps);
        Check(state == 4, "ESC で BASIC に戻る");
        Check(chgmodLast == 0, "終了時に CHGMOD で元の画面 (SCREEN 0) に戻す");
        Check(PalRgb(4) == 0x117 && PalRgb(15) == 0x777, "終了時にパレットを標準の色に戻す");
        Check(a8 == (sofaCfg ? 0xA0 : 0xF0) && Mapper.Reg[1] == 2, "スロットとマッパーを元に戻す (A8=" + a8.ToString("X2") + " FD=" + Mapper.Reg[1] + ")");
        return failures == 0 ? 0 : 1;
    }

    static void ReportDetect()
    {
        int ndev = Read(Sym("ndev"));
        int total = Peek16(Sym("total_kb"));
        int nunits = Peek16(Sym("nunits"));
        Console.Write("devices:");
        for (int i = 0; i < ndev; i++) Console.Write(" {0:X2}={1}KB", Read(Sym("dev_id") + i), Peek16(Sym("dev_kb") + i * 2));
        Console.WriteLine("  total {0}KB, units {1}", total, nunits);
        int st = Sym("slot_tab"), ns = Read(Sym("nslots"));
        string[] cls = { "---", "ROM", "RAM", "MAP", "BIO", "BAS", "SUB", "DSK", "FM " };
        for (int i = 0; i < ns; i++)
        {
            int e = st + i * 12;
            Console.WriteLine("  slot {0:X2}: kind {1} pages {2} {3} {4} {5}", Read(e), Read(e + 1), cls[Read(e + 2)], cls[Read(e + 3)], cls[Read(e + 4)], cls[Read(e + 5)]);
        }
        if (sofaCfg)
        {
            Check(total == 576, "合計 576KB (本体 64 + マッパー 512)");
            Check(SlotCls(0x8E) == "MAP MAP MAP MAP" && SlotCls(0x83) == "RAM RAM RAM RAM", "メモリマップ: 2-3 = マッパー, 3-0 = RAM");
            return;
        }
        if (mapperCfg)
        {
            Check(total == 576, "合計 576KB (64 + 512)");
            Check(ndev == 2 && Read(Sym("dev_id")) == 0x8E && Peek16(Sym("dev_kb")) == 512 && Read(Sym("dev_id") + 1) == 0x83 && Peek16(Sym("dev_kb") + 2) == 64, "2-3 = 512KB, 3-0 = 64KB");
            Check(nunits == 32 + 4 + 8, "テストの単位 44 (16KB x 36 + VRAM 8)");
            Check(SlotCls(0x00) == "BIO BAS --- ---" && SlotCls(0x87) == "SUB --- --- ---" && SlotCls(0x8B) == "--- DSK --- ---" && SlotCls(0x8F) == "--- FM  --- ---", "メモリマップ: BIOS / SUB / DSK / FM");
            Check(SlotCls(0x01) == "--- ROM ROM ---" && SlotCls(0x8E) == "MAP MAP MAP MAP" && SlotCls(0x82) == "--- --- --- ---", "メモリマップ: カートリッジの ROM・マッパー・空き");
        }
        else
        {
            Check(total == 64, "合計 64KB");
            Check(ndev == 1 && Read(Sym("dev_id")) == 0x83, "3-0 = 64KB");
            Check(nunits == 4 + 8, "テストの単位 12 (16KB x 4 + VRAM 8)");
            Check(SlotCls(0x83) == "RAM RAM RAM RAM", "メモリマップ: 3-0 は普通の RAM");
            int u = Sym("units");
            Check(Read(u) == 4 && Read(u + 8) == 1 && Read(u + 16) == 2 && (Read(u + 24) & 0x7F) == 3, "ページ 0 = 窓, 1 = 窓, 2 / 3 = その場でテスト");
        }
    }

    static string SlotCls(int id)
    {
        string[] cls = { "---", "ROM", "RAM", "MAP", "BIO", "BAS", "SUB", "DSK", "FM " };
        int st = Sym("slot_tab"), ns = Read(Sym("nslots"));
        for (int i = 0; i < ns; i++)
        {
            int e = st + i * 12;
            if (Read(e) == id) return cls[Read(e + 2)] + " " + cls[Read(e + 3)] + " " + cls[Read(e + 4)] + " " + cls[Read(e + 5)];
        }
        return "(none)";
    }

    // RAM の中身 (プログラム・変数 start-var_end と、退避場所・スタック C000h-C3FFh は除く)
    static byte[] Snapshot()
    {
        int varEnd = Sym("var_end"), load = Sym("start");
        var list = new List<byte>();
        if (sofaCfg)
        {
            for (int o = 0; o < sdMap.D.Length; o++)
            {
                int seg = o >> 14, off = o & 0x3FFF;
                if (seg == 1 && off >= load - 0x8000 && off < varEnd - 0x8000) continue;
                if (seg == 0 && off < 0x400) continue;
                list.Add(sdMap.D[o]);
            }
            list.AddRange(plain.D);
            return list.ToArray();
        }
        if (mapperCfg)
        {
            for (int o = 0; o < mainMap.D.Length; o++)
            {
                int seg = o >> 14, off = o & 0x3FFF;
                if (seg == 1 && off >= load - 0x8000 && off < varEnd - 0x8000) continue;
                if (seg == 0 && off < 0x400) continue;
                list.Add(mainMap.D[o]);
            }
            list.AddRange(sdMap.D);
        }
        else
        {
            for (int a = 0; a < 65536; a++)
            {
                if (a >= load && a < varEnd) continue;
                if (a >= 0xC000 && a < 0xC400) continue;
                list.Add(plain.D[a]);
            }
        }
        return list.ToArray();
    }

    static void CheckResults(byte[] before)
    {
        byte[] after = Snapshot();
        int diff = 0, first = -1;
        for (int i = 0; i < before.Length; i++) if (before[i] != after[i]) { if (first < 0) first = i; diff++; }
        Check(diff == 0, "テストのあとも RAM の中身が元のまま (違い " + diff + " バイト" + (first >= 0 ? ", 最初 " + first.ToString("X") : "") + ")");
        int errs = Peek16(Sym("err_cnt"));
        int u = Sym("units"), n = Peek16(Sym("nunits"));
        var stat = new StringBuilder();
        for (int i = 0; i < n; i++) stat.Append(Read(u + i * 8 + 4));
        Console.WriteLine("unit status: " + stat);
        if (mapperCfg)
        {
            int fu = Peek16(Sym("ferr_unit"));
            Check(errs == 3, "誤り 3 回 (55, 00, アドレス でビット 3 が 1 のまま) (" + errs + ")");
            Check(Read(fu + 1) == 0x8E && Read(fu + 2) == 12 && Peek16(Sym("ferr_off")) == 0x0A3F && Read(Sym("ferr_w")) == 0x55 && Read(Sym("ferr_r")) == 0x5D,
                string.Format("最初の誤り = 2-3 SEG 12 +0A3F W:55 R:5D (slot {0:X2} seg {1} +{2:X4} W:{3:X2} R:{4:X2})", Read(fu + 1), Read(fu + 2), Peek16(Sym("ferr_off")), Read(Sym("ferr_w")), Read(Sym("ferr_r"))));
            string exp = new string('1', 12) + "2" + new string('1', 19) + "1111" + "11111111";
            Check(stat.ToString() == exp, "区画の結果: 2-3 の SEG 12 だけ NG、ほか (VRAM も) OK");
            Check(Read(Sym("dev_err")) == 1 && Read(Sym("dev_err") + 1) == 0 && Read(Sym("vram_err")) == 0, "右の欄: 2-3 に ERR");
        }
        else
        {
            int fu = Peek16(Sym("ferr_unit"));
            if (passCfg) { Check(errs == 0 && stat.ToString().Trim('1', sofaCfg ? '4' : '1') == "", "誤りなし: 全部 OK (" + errs + ")" + (sofaCfg ? " (3-0 のページ 2/3 は窓がないので飛ばす)" : "")); return; }
            Check(errs == 3, "VRAM の誤り 3 回 (AA, 00, アドレス でビット 2 が 1 のまま) (" + errs + ")");
            Check((Read(fu) & 0x7F) == 6 && Read(fu + 2) == 5 && Peek16(Sym("ferr_off")) == 0x1A3F && Read(Sym("ferr_w")) == 0xAA && Read(Sym("ferr_r")) == 0xAE,
                string.Format("最初の誤り = VRAM +15A3F W:AA R:AE (block {0} +{1:X4} W:{2:X2} R:{3:X2})", Read(fu + 2), Peek16(Sym("ferr_off")), Read(Sym("ferr_w")), Read(Sym("ferr_r"))));
            Check(stat.ToString() == "1111" + "11111211", "区画の結果: VRAM のブロック 5 だけ NG");
            Check(Read(Sym("vram_err")) == 1, "右の欄: VRAM に ERR");
        }
    }

    static Dictionary<string, int> syms;
    static int Sym(string name)
    {
        if (syms == null)
        {
            syms = new Dictionary<string, int>();
            foreach (var line in File.ReadAllLines("build/cybermem.sym"))
            {
                var m = System.Text.RegularExpressions.Regex.Match(line, @"^(\S+?):?\s+EQU\s+0x([0-9A-Fa-f]+)");
                if (m.Success) syms[m.Groups[1].Value] = Convert.ToInt32(m.Groups[2].Value, 16);
            }
        }
        return syms[name];
    }

    // ---- BIOS の代わり
    static bool Bios(ushort pc)
    {
        if (pc == 0xF37D) { cpu.A = 0xFF; cpu.PC = cpu.Pop(); return true; }    // BDOS: ファイルはない
        if (pc >= 0x0200 || DevFor(0) != bios) return false;
        switch (pc)
        {
            case 0x000C: cpu.A = SlotDev(cpu.A).Read(cpu.HL); break;                   // RDSLT
            case 0x0014: SlotDev(cpu.A).Write(cpu.HL, cpu.E); break;                   // WRSLT
            case 0x0024:                                                               // ENASLT
                {
                    int id = cpu.A, page = cpu.H >> 6, p = id & 3, s = (id >> 2) & 3;
                    a8 = (byte)((a8 & ~(3 << page * 2)) | p << page * 2);
                    if ((id & 0x80) != 0) sub[p] = (byte)((sub[p] & ~(3 << page * 2)) | s << page * 2);
                    break;
                }
            case 0x005F:                                                               // CHGMOD
                chgmodCount++; chgmodLast = cpu.A;
                if (cpu.A == 7) Array.Clear(vram, 0, vram.Length);
                break;
            case 0x00A2: chput.Append((char)cpu.A); break;                             // CHPUT
            case 0x009F: cpu.A = 13; Console.WriteLine("CHPUT so far: " + chput.ToString().Replace("\r", "").Replace("\n", " / ")); break;    // CHGET (デバッグ版)
            case 0x0156: break;                                                        // KILBUF
            default: return false;
        }
        cpu.PC = cpu.Pop();
        return true;
    }

    static byte In(byte p)
    {
        switch (p)
        {
            case 0xA8: return a8;
            case 0xA9: { int row = ppiC & 15; return row < 11 ? (byte)~keys[row] : (byte)0xFF; }
            case 0xAA: return ppiC;
            case 0xA2: return psgReg[psgSel];
            case 0x98: return vram[vptr++ & 0x1FFFF];
            case 0xD9: if (!kanjiRom) return 0xFF; return KanjiGlyph(kjAddr)[kjIdx++ & 31];
            case 0x99:
                latch = -1;
                switch (vreg[15] & 15)
                {
                    case 0: if (frameFlag) { frameFlag = false; return 0x80; } return 0;
                    case 1: return 0x04;        // V9958
                    case 2: return (byte)(0x80 | (vdpBD ? 0x10 : 0));        // TR=1, CE=0 (コマンドはすぐ終わる)
                    case 7: return vdpCol;
                    case 8: return (byte)vdpBX;
                    case 9: return (byte)(0xFE | vdpBX >> 8);
                }
                return 0;
        }
        return 0xFF;
    }

    static void Out(byte p, byte v)
    {
        switch (p)
        {
            case 0xA8: a8 = v; break;
            case 0xD8: kjAddr = (kjAddr & 0xFC0) | (v & 0x3F); kjIdx = 0; break;
            case 0xD9: kjAddr = (kjAddr & 0x3F) | (v & 0x3F) << 6; kjIdx = 0; break;
            case 0xAA: ppiC = v; break;
            case 0x98: { int va = vptr++ & 0x1FFFF; int vb = ((vreg[2] >> 5) & 1) * 0x10000; if (va >= vb && va < vb + 0xD400) visWrites++; vram[va] = v; break; }
            case 0x99:
                if (latch < 0) { latch = v; break; }
                if ((v & 0x80) != 0) SetReg(v & 0x3F, (byte)latch);
                else vptr = (vreg[14] & 7) << 14 | (v & 0x3F) << 8 | latch;
                latch = -1;
                break;
            case 0x9A: palReg[palPtr++ & 31] = v; break;
            case 0x9B:
                {
                    int r = vreg[17] & 0x3F;
                    if (r != 17) SetReg(r, v);
                    if ((vreg[17] & 0x80) == 0) vreg[17] = (byte)((r + 1) & 0x3F);
                    break;
                }
            case 0xFC: case 0xFD: case 0xFE: case 0xFF: Mapper.Reg[p - 0xFC] = v; break;
            case 0xA0: psgSel = v & 15; break;
            case 0xA1: psgReg[psgSel] = v; if (psgSel == 8 && (v & 15) > psgVolMax) psgVolMax = v & 15; break;
            case 0x7C: opllSel = v & 63; break;
            case 0x7D: if (opllSel == 0x20 && (v & 0x10) != 0 && (opll[0x20] & 0x10) == 0) fmKeyOns++; opll[opllSel] = v; break;
        }
    }

    // VDP コマンド (SCREEN 7: 512x212, 1 バイトに 2 ドット)
    static int lmmcLeft, lmmcX, lmmcY, lmmcI, lmmcLog, visWrites;
    static bool vdpBD, vramFault; static int vdpBX; static byte vdpCol;
    // 点の色 (vramFault のときは 15A3Fh のビット 2 が 1 のまま = 壊れた VRAM)
    static int Dot(int x, int y)
    {
        int a = (y * 256 + (x >> 1)) & 0x1FFFF; int b = vram[a];
        if (vramFault && a == 0x15A3F) b |= 0x04;
        return (x & 1) == 0 ? b >> 4 : b & 15;
    }
    static int R16(int r, int mask) { return (vreg[r] | vreg[r + 1] << 8) & mask; }
    static void PSet(int x, int y, int c, int log)
    {
        if ((log & 8) != 0 && (c & 15) == 0) return;    // TIMP など: 色 0 は書かない
        if (x < 0 || x > 511 || y < 0 || y > 1023) throw new Exception(string.Format("dot outside the screen ({0},{1}) PC={2:X4}", x, y, cpu.PC));
        int a = (y * 256 + (x >> 1)) & 0x1FFFF;
        if ((x & 1) == 0) vram[a] = (byte)((vram[a] & 0x0F) | (c & 15) << 4); else vram[a] = (byte)((vram[a] & 0xF0) | (c & 15));
    }
    static void SetReg(int r, byte v)
    {
        vreg[r] = v;
        if (r == 9 || r == 18 || r == 23) dispRegWrites++;
        if (r == 16) palPtr = (v & 15) * 2;
        if (r == 44 && lmmcLeft > 0)
        {
            int nx = R16(40, 511); if (nx == 0) nx = 512;
            PSet(lmmcX + lmmcI % nx, lmmcY + lmmcI / nx, v, lmmcLog); lmmcI++; lmmcLeft--;
        }
        if (r != 46) return;
        int dx = R16(36, 511), dy = R16(38, 1023), w = R16(40, 1023), h = R16(42, 1023);
        int log = v & 15;
        switch (v >> 4)
        {
            case 0x8:
                if (w == 0) w = 512; if (h == 0) h = 1024;
                for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) PSet(dx + x, dy + y, vreg[44], log);
                break;
            case 0xB:
                lmmcX = dx; lmmcY = dy; lmmcI = 0; lmmcLeft = w * h; lmmcLog = log;
                PSet(dx, dy, vreg[44], log); lmmcI = 1; lmmcLeft--;
                break;
            case 0x7:
                {
                    int arg = vreg[45]; bool maj = (arg & 1) != 0;
                    int dix = (arg & 4) != 0 ? -1 : 1, diy = (arg & 8) != 0 ? -1 : 1;
                    int x = dx, y = dy, err = 0;
                    for (int i = 0; i <= w; i++)
                    {
                        PSet(x, y, vreg[44], log);
                        if (maj) { y += diy; err += h; if (2 * err >= w) { x += dix; err -= w; } }
                        else { x += dix; err += h; if (2 * err >= w) { y += diy; err -= w; } }
                    }
                    break;
                }
            case 0xC:   // HMMV
                if (w == 0) w = 512; if (h == 0) h = 1024;
                for (int y = 0; y < h; y++) for (int x = 0; x < w; x += 2) vram[((dy + y) * 256 + ((dx + x) >> 1)) & 0x1FFFF] = vreg[44];
                break;
            case 0x6:   // SRCH (EQ = 1: その色でない点を探す)
                {
                    int sx = R16(32, 511), sy = R16(34, 1023), cl = vreg[44] & 15; bool eq = (vreg[45] & 2) != 0; int step = (vreg[45] & 4) != 0 ? -1 : 1;
                    vdpBD = false;
                    for (int x = sx; x >= 0 && x < 512; x += step) if ((Dot(x, sy) == cl) ^ eq) { vdpBD = true; vdpBX = x; break; }
                    break;
                }
            case 0x4:   // POINT
                vdpCol = (byte)Dot(R16(32, 511), R16(34, 1023));
                break;
            case 0xD:   // HMMM (バイト単位の転送)
                {
                    int sx = R16(32, 511), sy = R16(34, 1023);
                    if (w == 0) w = 512; if (h == 0) h = 1024;
                    for (int y = 0; y < h; y++) for (int x = 0; x < w; x += 2) vram[((dy + y) * 256 + ((dx + x) >> 1)) & 0x1FFFF] = vram[((sy + y) * 256 + ((sx + x) >> 1)) & 0x1FFFF];
                    break;
                }
            default: throw new Exception("unsupported VDP command " + v.ToString("X2"));
        }
    }

    static int PalRgb(int i) { return (palReg[i * 2] >> 4) << 8 | (palReg[i * 2 + 1] & 15) << 4 | palReg[i * 2] & 15; }
    static Color PalColor(int i)
    {
        int c = PalRgb(i & 15);
        return Color.FromArgb(((c >> 8) & 7) * 255 / 7, ((c >> 4) & 7) * 255 / 7, (c & 7) * 255 / 7);
    }

    // 512x212 を縦 2 倍 (実機の見た目に近い) で
    static void Render(string file)
    {
        const int border = 8;
        using (var bmp = new Bitmap(512 + border * 4, (212 + border * 2) * 2))
        {
            Color bc = PalColor(vreg[7] & 15);
            for (int y = 0; y < bmp.Height; y++) for (int x = 0; x < bmp.Width; x++) bmp.SetPixel(x, y, bc);
            var pc = new Color[16];
            for (int i = 0; i < 16; i++) pc[i] = PalColor(i);
            for (int y = 0; y < 212; y++)
                for (int x = 0; x < 512; x++)
                {
                    int b = vram[((vreg[2] >> 5) & 1) * 0x10000 + y * 256 + (x >> 1)];
                    int c = (x & 1) == 0 ? b >> 4 : b & 15;
                    bmp.SetPixel(x + border * 2, (y + border) * 2, pc[c]);
                    bmp.SetPixel(x + border * 2, (y + border) * 2 + 1, pc[c]);
                }
            bmp.Save(file, ImageFormat.Png);
        }
        Console.WriteLine("wrote " + file);
    }

    // 漢字 ROM の番号 (0-4095) -> 32 バイト (左上 8, 右上 8, 左下 8, 右下 8)
    static byte[] KanjiGlyph(int n)
    {
        byte[] g;
        if (kjCache.TryGetValue(n, out g)) return g;
        g = new byte[32];
        int m = n < 1024 ? n : n + 512, ku = m / 96, ten = m % 96;
        if (ku >= 1 && ku <= 47 && ten >= 1 && ten <= 94)
        {
            string ch = Encoding.GetEncoding(51932).GetString(new byte[] { (byte)(0xA0 + ku), (byte)(0xA0 + ten) });
            using (var bmp = new Bitmap(16, 16))
            using (var gr = Graphics.FromImage(bmp))
            using (var font = new Font("MS Gothic", 16f, FontStyle.Regular, GraphicsUnit.Pixel))
            {
                gr.TextRenderingHint = TextRenderingHint.SingleBitPerPixelGridFit;
                gr.Clear(Color.Black);
                gr.DrawString(ch, font, Brushes.White, -2, 0, StringFormat.GenericTypographic);
                for (int y = 0; y < 16; y++)
                    for (int x = 0; x < 16; x++)
                        if (bmp.GetPixel(x, y).R > 128) g[(y < 8 ? 0 : 16) + (x < 8 ? 0 : 8) + (y & 7)] |= (byte)(0x80 >> (x & 7));
            }
        }
        kjCache[n] = g;
        return g;
    }

    // BIOS フォントの代わり (Consolas)。左 6 ドットに収める
    static void MakeFont(int addr)
    {
        using (var bmp = new Bitmap(8, 8))
        using (var g = Graphics.FromImage(bmp))
        using (var font = new Font("Consolas", 8f, FontStyle.Regular, GraphicsUnit.Pixel))
        {
            g.TextRenderingHint = TextRenderingHint.SingleBitPerPixelGridFit;
            for (int ch = 32; ch < 0x80; ch++)
            {
                g.Clear(Color.Black);
                g.DrawString(((char)ch).ToString(), font, Brushes.White, -1, -1);
                for (int y = 0; y < 8; y++)
                {
                    int b = 0;
                    for (int x = 0; x < 6; x++) if (bmp.GetPixel(x, y).R > 128) b |= 0x80 >> x;
                    bios.D[addr + ch * 8 + y] = (byte)b;
                }
            }
        }
    }
}
