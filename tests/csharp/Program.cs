// Parity test for the C# settling solver. Replays a scenario written by
// tests/make_settle_fixture.gd (run on the standard Godot build, so it used
// the GDScript solver) and checks the C# solver ends up with the same ground,
// both on the whole grid and through moving windows like the game uses.
// Run:  dotnet run --project tests/csharp -- <fixture file>
using System;
using System.IO;
using DiggerGame;

class State
{
    public float[] Height, Loose, LooseMat, Compaction, TanCell, LayerMat;
    public byte[] Grass, LayerCount;

    public static State Read(BinaryReader r, int n)
    {
        return new State
        {
            Height = Floats(r, n), Loose = Floats(r, n), LooseMat = Floats(r, n * 4),
            Compaction = Floats(r, n), TanCell = Floats(r, n), Grass = r.ReadBytes(n),
            LayerCount = r.ReadBytes(n), LayerMat = Floats(r, n * SettleCore.Layers * 4),
        };
    }

    public static float[] Floats(BinaryReader r, int n)
    {
        var a = new float[n];
        for (int i = 0; i < n; i++) a[i] = r.ReadSingle();
        return a;
    }

    public State Clone() => new State
    {
        Height = (float[])Height.Clone(), Loose = (float[])Loose.Clone(), LooseMat = (float[])LooseMat.Clone(),
        Compaction = (float[])Compaction.Clone(), TanCell = (float[])TanCell.Clone(), Grass = (byte[])Grass.Clone(),
        LayerCount = (byte[])LayerCount.Clone(), LayerMat = (float[])LayerMat.Clone(),
    };
}

static class Program
{
    static int failures;
    static int Margin = 24;

    static void Check(bool ok, string msg)
    {
        Console.WriteLine((ok ? "  ok   " : "  FAIL ") + msg);
        if (!ok) failures++;
    }

    static double MaxDiff(float[] a, float[] b)
    {
        double d = 0;
        for (int i = 0; i < a.Length; i++) d = Math.Max(d, Math.Abs((double)a[i] - b[i]));
        return d;
    }

    static double Compare(State a, State b)
    {
        return Math.Max(Math.Max(MaxDiff(a.Height, b.Height), MaxDiff(a.Loose, b.Loose)),
            Math.Max(MaxDiff(a.LooseMat, b.LooseMat), Math.Max(MaxDiff(a.Compaction, b.Compaction),
                MaxDiff(a.TanCell, b.TanCell))));
    }

    /// The most any layer differs by (only those a column has), and how many
    /// columns don't have the same number of them.
    static (double, int) CompareLayers(State a, State b)
    {
        double d = 0;
        int odd = 0;
        for (int i = 0; i < a.LayerCount.Length; i++)
        {
            if (a.LayerCount[i] != b.LayerCount[i])
            {
                odd++;
                continue;
            }
            for (int q = 0; q < a.LayerCount[i] * 4; q++)
            {
                int at = i * SettleCore.Layers * 4 + q;
                d = Math.Max(d, Math.Abs((double)a.LayerMat[at] - b.LayerMat[at]));
            }
        }
        return (d, odd);
    }

    static void CheckLayers(State a, State b, double tolerance)
    {
        var (d, odd) = CompareLayers(a, b);
        int most = 0, layered = 0;
        foreach (byte c in b.LayerCount)
        {
            most = Math.Max(most, c);
            layered += c > 0 ? 1 : 0;
        }
        // Whether soil joins a layer or starts one can hang on the last digit, so
        // now and then a column comes out differently.
        Check(odd <= layered / 100 && d < tolerance && most == SettleCore.Layers,
            $"and so do its layers (max difference {d:E1} m, {odd} of {layered} layered columns with another number)");
    }

    static double[] MaterialTotals(State s)
    {
        var t = new double[4];
        for (int i = 0; i < s.LooseMat.Length; i++) t[i % 4] += s.LooseMat[i];
        return t;
    }

    static SettleWindow Whole(SettleParams p, State s, float[] orig, byte[] sand)
    {
        return new SettleWindow
        {
            Rect = new GridRect(0, 0, p.Cells + 1, p.Cells + 1),
            Height = s.Height, Loose = s.Loose, LooseMat = s.LooseMat, Compaction = s.Compaction,
            TanCell = s.TanCell, Grass = s.Grass, Orig = orig, SandMask = sand,
            LayerCount = s.LayerCount, LayerMat = s.LayerMat,
        };
    }

    /// The game's way: cut a window around the active region, settle, copy back.
    static int RunWindowed(SettleParams p, State s, float[] orig, byte[] sand, ref GridRect active, int passesWanted,
        double dt = 0.0, int clock = 0)
    {
        int n = p.Cells + 1, done = 0;
        var terrain = new GridRect(0, 0, n, n);
        while (active.HasArea && done < passesWanted)
        {
            var wr = active.Grow(Margin).Intersect(terrain);
            var win = new SettleWindow { Rect = wr };
            int cnt = wr.W * wr.H;
            win.Height = new float[cnt]; win.Loose = new float[cnt]; win.LooseMat = new float[cnt * 4];
            win.Compaction = new float[cnt]; win.TanCell = new float[cnt]; win.Orig = new float[cnt];
            win.Grass = new byte[cnt]; win.SandMask = new byte[cnt];
            const int per = SettleCore.Layers * 4;
            win.LayerCount = new byte[cnt]; win.LayerMat = new float[cnt * per];
            for (int z = 0; z < wr.H; z++)
            {
                int src = (wr.Z + z) * n + wr.X, dst = z * wr.W;
                Array.Copy(s.Height, src, win.Height, dst, wr.W);
                Array.Copy(s.Loose, src, win.Loose, dst, wr.W);
                Array.Copy(s.LooseMat, src * 4, win.LooseMat, dst * 4, wr.W * 4);
                Array.Copy(s.Compaction, src, win.Compaction, dst, wr.W);
                Array.Copy(s.TanCell, src, win.TanCell, dst, wr.W);
                Array.Copy(orig, src, win.Orig, dst, wr.W);
                Array.Copy(s.Grass, src, win.Grass, dst, wr.W);
                Array.Copy(sand, src, win.SandMask, dst, wr.W);
                Array.Copy(s.LayerCount, src, win.LayerCount, dst, wr.W);
                Array.Copy(s.LayerMat, src * per, win.LayerMat, dst * per, wr.W * per);
            }
            var before = SettleCore.Snapshot(win);
            int got = SettleCore.Run(p, win, ref active, out GridRect dirty, Math.Min(10, passesWanted - done),
                dt, clock);
            done += Math.Max(got, 1);
            // Copy back only the cells that changed, as the game does.
            foreach (int k in SettleCore.Changed(win, dirty, before))
            {
                int i = (wr.Z + k / wr.W) * n + wr.X + k % wr.W;
                s.Height[i] = win.Height[k];
                s.Loose[i] = win.Loose[k];
                Array.Copy(win.LooseMat, k * 4, s.LooseMat, i * 4, 4);
                s.Compaction[i] = win.Compaction[k];
                s.TanCell[i] = win.TanCell[k];
                s.Grass[i] = win.Grass[k];
                s.LayerCount[i] = win.LayerCount[k];
                Array.Copy(win.LayerMat, k * per, s.LayerMat, i * per, win.LayerCount[k] * 4);
            }
        }
        return done;
    }

    static int Main(string[] args)
    {
        string path = args.Length > 0 ? args[0] : "/tmp/settle_fixture.bin";
        using var r = new BinaryReader(File.OpenRead(path));
        var p = new SettleParams { Cells = r.ReadInt32() };
        p.CellSize = r.ReadSingle(); p.CompactedStrength = r.ReadSingle(); p.FloorHeight = r.ReadSingle();
        p.Epsilon = r.ReadSingle(); p.TopsoilDepth = r.ReadSingle(); p.GravelDepth = r.ReadSingle();
        p.SandTop = r.ReadSingle(); p.SandBottom = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.TanLoose[m] = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.TanSolid[m] = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.Swell[m] = r.ReadSingle();
        p.SlideAccel = r.ReadSingle(); p.SlideStart = r.ReadSingle(); p.SlideMax = r.ReadSingle();
        p.SlideLayer = r.ReadSingle(); p.SlideRestFrames = r.ReadInt32();
        p.Finish();
        var active0 = new GridRect(r.ReadInt32(), r.ReadInt32(), r.ReadInt32(), r.ReadInt32());
        int n = (p.Cells + 1) * (p.Cells + 1);
        var before = State.Read(r, n);
        var orig = State.Floats(r, n);
        var sand = r.ReadBytes(n);
        int midPasses = r.ReadInt32();
        var mid = State.Read(r, n);
        int restPasses = r.ReadInt32();
        var rest = State.Read(r, n);
        int slideFrames = r.ReadInt32();
        var sliding = State.Read(r, n);

        Console.WriteLine("C# settling solver vs GDScript");
        var s = before.Clone();
        var active = active0;
        int got = SettleCore.Run(p, Whole(p, s, orig, sand), ref active, out _, midPasses);
        Check(got == midPasses, $"ran {got} passes");
        double d = Compare(s, mid);
        Check(d < 1e-5, $"after {midPasses} passes the ground matches (max difference {d:E1} m)");
        CheckLayers(s, mid, 1e-5);
        got += SettleCore.Run(p, Whole(p, s, orig, sand), ref active, out _, 100000);
        Check(!active.HasArea, $"came to rest after {got} passes (GDScript: {restPasses})");
        d = Compare(s, rest);
        Check(d < 1e-4, $"at rest the ground matches (max difference {d:E1} m)");
        CheckLayers(s, rest, 1e-4);
        var t0 = MaterialTotals(before);
        var t1 = MaterialTotals(s);
        double collapsed = 0, drift = 0;
        for (int m = 0; m < 4; m++) collapsed += t1[m] - t0[m];
        // Soil as it was in the ground: broken-off walls bulk up, but none is made or lost.
        double h0 = 0, h1 = 0;
        for (int i = 0; i < n; i++)
        {
            h0 += (double)before.Height[i] - before.Loose[i];
            h1 += (double)s.Height[i] - s.Loose[i];
        }
        drift = Math.Abs(h1 - h0 + collapsed) * p.CellSize * p.CellSize;
        Check(drift < 1e-3, $"soil conserved (drift {drift:E1} m3, {collapsed * p.CellSize * p.CellSize:F3} m3 of wall collapsed)");

        Console.WriteLine("sliding at speed");
        var sl = before.Clone();
        var al = active0;
        for (int frame = 1; frame <= slideFrames; frame++)
            RunWindowed(p, sl, orig, sand, ref al, 4, 1.0 / 240.0, frame);
        d = Compare(sl, sliding);
        Check(d < 1e-4, $"after {slideFrames} frames the slide matches (max difference {d:E1} m)");
        CheckLayers(sl, sliding, 1e-4);
        Check(al.HasArea, "and is still going");

        Console.WriteLine("windowed, like the game");
        var sw = before.Clone();
        var aw = active0;
        int wpasses = RunWindowed(p, sw, orig, sand, ref aw, 100000);
        d = Compare(sw, s);
        Check(!aw.HasArea && d < 1e-6, $"same result through moving windows ({wpasses} passes, max difference {d:E1} m)");
        CheckLayers(sw, s, 1e-6);

        double worst = 0;
        foreach (int mg in new[] { 2, 8, 64 })
        {
            Margin = mg;
            var sx = before.Clone();
            var ax = active0;
            RunWindowed(p, sx, orig, sand, ref ax, 100000);
            worst = Math.Max(worst, Compare(sx, s));
        }
        Margin = 24;
        Check(worst == 0.0, $"and with tight or loose windows (max difference {worst:E1} m)");
        Console.WriteLine("speed");
        for (int run = 0; run < 3; run++)
        {
            var sp = before.Clone();
            var ap = active0;
            var watch = System.Diagnostics.Stopwatch.StartNew();
            int spPasses = SettleCore.Run(p, Whole(p, sp, orig, sand), ref ap, out _, 100000);
            watch.Stop();
            if (run == 2)  // after the JIT has warmed up
                Console.WriteLine($"  {spPasses} passes over the 65x65 test plot in {watch.Elapsed.TotalMilliseconds:F1} ms");
        }

        if (failures == 0) Console.WriteLine("ALL TESTS PASSED");
        return failures > 0 ? 1 : 0;
    }
}
