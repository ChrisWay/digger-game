// Tests for the C# settling solver. Settles a plot of ground written by
// tests/make_settle_fixture.gd and checks that it comes to rest with every slope
// gentle enough and no soil lost, that slides take time, and that moving windows
// like the game uses give the same ground as the whole plot.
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

    static void CheckLayers(State a, State b)
    {
        var (d, odd) = CompareLayers(a, b);
        Check(odd == 0 && d == 0.0, $"and the same layers (max difference {d:E1} m, {odd} columns with another number)");
    }

    /// How far (m) the worst slope is over what it can stand at, by the rules
    /// written out again here: loose soil by its slope limit, a native face by its
    /// material.
    static double WorstSlope(SettleParams p, State s, float[] orig, byte[] sand)
    {
        int n = p.Cells + 1;
        double worst = 0;
        for (int i = 0; i < n * n; i++)
            foreach (var (dx, dz) in new[] { (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1) })
            {
                int x = i % n + dx, z = i / n + dz;
                if (x < 0 || z < 0 || x >= n || z >= n) continue;
                int j = z * n + x;
                double dist = p.CellSize * Math.Sqrt(dx * dx + dz * dz);
                if (s.Loose[i] > 1e-6f)
                    worst = Math.Max(worst, Math.Min((double)s.Height[i] - s.Height[j] - s.TanCell[i] * dist, s.Loose[i]));
                double top = (double)s.Height[i] - s.Loose[i];
                int m = SettleCore.MaterialAt(p, orig[i], sand[i], top - 0.01);
                if (top > p.FloorHeight + 0.01)
                    worst = Math.Max(worst, top - s.Height[j] - p.TanSolid[m] * dist);
            }
        return worst;
    }

    /// How many columns have layers, and the most any has.
    static (int, int) Layered(State s)
    {
        int count = 0, most = 0;
        foreach (byte c in s.LayerCount)
        {
            count += c > 0 ? 1 : 0;
            most = Math.Max(most, c);
        }
        return (count, most);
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

        Console.WriteLine("settling the whole plot");
        double steep = WorstSlope(p, before, orig, sand);
        Check(steep > 1.0, $"it starts too steep (by up to {steep:F2} m)");
        var s = before.Clone();
        var active = active0;
        int got = SettleCore.Run(p, Whole(p, s, orig, sand), ref active, out _, 100000);
        Check(!active.HasArea, $"came to rest after {got} passes");
        double d = WorstSlope(p, s, orig, sand);
        Check(d < 0.005, $"no slope is steeper than it can stand (worst is {d * 1000.0:F2} mm over)");
        var (layered, most) = Layered(s);
        Check(layered > 100 && most == SettleCore.Layers, $"with soil in layers ({layered} columns, up to {most})");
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
        const int slideFrames = 20;
        var sl = before.Clone();
        var al = active0;
        for (int frame = 1; frame <= slideFrames; frame++)
            SettleCore.Run(p, Whole(p, sl, orig, sand), ref al, out _, 4, 1.0 / 240.0, frame);
        double slid = MaxDiff(sl.Height, before.Height), all = MaxDiff(s.Height, before.Height);
        Check(slid > 0.02 && slid < all * 0.8, $"after {slideFrames} frames it is part of the way ({slid:F2} of {all:F2} m)");
        Check(al.HasArea, "and is still going");
        Array.Fill(p.SlideStamp, -p.SlideRestFrames - 1);
        var sm = before.Clone();
        var am = active0;
        for (int frame = 1; frame <= slideFrames; frame++)
            RunWindowed(p, sm, orig, sand, ref am, 4, 1.0 / 240.0, frame);
        d = Compare(sm, sl);
        Check(d == 0.0, $"the same through moving windows (max difference {d:E1} m)");
        CheckLayers(sm, sl);

        Console.WriteLine("windowed, like the game");
        var sw = before.Clone();
        var aw = active0;
        int wpasses = RunWindowed(p, sw, orig, sand, ref aw, 100000);
        d = Compare(sw, s);
        Check(!aw.HasArea && d == 0.0, $"same result through moving windows ({wpasses} passes, max difference {d:E1} m)");
        CheckLayers(sw, s);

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
