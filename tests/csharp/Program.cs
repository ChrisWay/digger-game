// Tests for the parts of the ground that don't need Godot. Settles a plot of ground
// written by tests/make_settle_fixture.gd and checks that it comes to rest with
// every slope gentle enough and no soil lost, and that slides take time. Then digs,
// tips and rolls all over it and checks that no soil is made or lost.
// Run:  dotnet run --project tests/csharp -- <fixture file>
using System;
using System.IO;
using System.Runtime.Intrinsics;
using DiggerGame;

static class Program
{
    static int failures;

    static void Check(bool ok, string msg)
    {
        Console.WriteLine((ok ? "  ok   " : "  FAIL ") + msg);
        if (!ok) failures++;
    }

    static void Floats(BinaryReader r, float[] a)
    {
        for (int i = 0; i < a.Length; i++) a[i] = r.ReadSingle();
    }

    static void Bytes(BinaryReader r, byte[] a) => r.ReadBytes(a.Length).CopyTo(a, 0);

    /// The plot, and the part of it that has been worked.
    static (SoilGrid, GridRect) Read(string path)
    {
        using var r = new BinaryReader(File.OpenRead(path));
        int cells = r.ReadInt32();
        double cellSize = r.ReadSingle();
        var p = new SoilRules { CompactedStrength = r.ReadSingle(), FloorHeight = r.ReadSingle() };
        p.Epsilon = r.ReadSingle(); p.TopsoilDepth = r.ReadSingle(); p.GravelDepth = r.ReadSingle();
        p.SandTop = r.ReadSingle(); p.SandBottom = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.TanLoose[m] = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.TanSolid[m] = r.ReadSingle();
        for (int m = 0; m < 4; m++) p.Swell[m] = r.ReadSingle();
        p.SlideAccel = r.ReadSingle(); p.SlideStart = r.ReadSingle(); p.SlideMax = r.ReadSingle();
        p.SlideLayer = r.ReadSingle(); p.SlideRestFrames = r.ReadInt32();
        p.CompactReach = 0.4;
        p.Finish();
        var worked = new GridRect(r.ReadInt32(), r.ReadInt32(), r.ReadInt32(), r.ReadInt32());
        var g = new SoilGrid(p, cells, cellSize);
        foreach (var a in new[] { g.Height, g.Loose, g.LooseMat, g.Compaction, g.TanCell }) Floats(r, a);
        Bytes(r, g.Grass);
        Bytes(r, g.LayerCount);
        Floats(r, g.LayerMat);
        Floats(r, g.Orig);
        Bytes(r, g.SandMask);
        return (g, worked);
    }

    static double MaxDiff(float[] a, float[] b)
    {
        double d = 0;
        for (int i = 0; i < a.Length; i++) d = Math.Max(d, Math.Abs((double)a[i] - b[i]));
        return d;
    }

    /// How far (m) the worst slope is over what it can stand at, by the rules
    /// written out again here: loose soil by its slope limit, a native face by its
    /// material.
    static double WorstSlope(SoilGrid g)
    {
        int n = g.Side;
        double worst = 0;
        for (int i = 0; i < n * n; i++)
            foreach (var (dx, dz) in new[] { (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1) })
            {
                int x = i % n + dx, z = i / n + dz;
                if (x < 0 || z < 0 || x >= n || z >= n) continue;
                int j = z * n + x;
                double dist = g.CellSize * Math.Sqrt(dx * dx + dz * dz);
                if (g.Loose[i] > 1e-6f)
                    worst = Math.Max(worst, Math.Min((double)g.Height[i] - g.Height[j] - g.TanCell[i] * dist, g.Loose[i]));
                double top = (double)g.Height[i] - g.Loose[i];
                if (top > g.Rules.FloorHeight + 0.01)
                    worst = Math.Max(worst, top - g.Height[j] - g.Rules.TanSolid[g.NativeUnder(i)] * dist);
            }
        return worst;
    }

    /// How many columns have layers, and the most any has.
    static (int, int) Layered(SoilGrid g)
    {
        int count = 0, most = 0;
        foreach (byte c in g.LayerCount)
        {
            count += c > 0 ? 1 : 0;
            most = Math.Max(most, c);
        }
        return (count, most);
    }

    /// The most that the thickness of a column's loose soil differs from what is in
    /// it, or that a layer has more in it than the whole column.
    static double WorstColumn(SoilGrid g)
    {
        double worst = 0;
        for (int i = 0; i < g.Loose.Length; i++)
        {
            double thick = 0;
            for (int m = 0; m < 4; m++)
            {
                double there = g.LooseMat[i * 4 + m], layers = 0;
                thick += there * (1.0 + g.Rules.Swell[m] * (1.0 - g.Compaction[i]));
                for (int k = 0; k < g.LayerCount[i]; k++) layers += g.LayerMat[(i * SoilGrid.Layers + k) * 4 + m];
                worst = Math.Max(worst, layers - there);
            }
            worst = Math.Max(worst, Math.Abs(thick - g.Loose[i]));
        }
        return worst;
    }

    static void Settling(string path)
    {
        Console.WriteLine("settling the whole plot");
        var (before, worked) = Read(path);
        double steep = WorstSlope(before);
        Check(steep > 1.0, $"it starts too steep (by up to {steep:F2} m)");
        var (g, active) = Read(path);
        int passes = SettleCore.Run(g, ref active, out var dirty, 100000);
        Check(!active.HasArea, $"came to rest after {passes} passes");
        double d = WorstSlope(g);
        Check(d < 0.005, $"no slope is steeper than it can stand (worst is {d * 1000.0:F2} mm over)");
        var (layered, most) = Layered(g);
        Check(layered > 100 && most == SoilGrid.Layers, $"with soil in layers ({layered} columns, up to {most})");
        d = WorstColumn(g);
        Check(d < 1e-4, $"that add up (to {d:E1} m)");
        // Soil as it was in the ground: broken-off walls bulk up, but none is made or lost.
        double drift = Math.Abs(g.SoilVolume() - before.SoilVolume());
        double solid = 0;
        for (int i = 0; i < g.Height.Length; i++)
            solid += (double)before.Height[i] - before.Loose[i] - g.Height[i] + g.Loose[i];
        Check(drift < 1e-3, $"soil conserved (drift {drift:E1} m3, {solid * g.CellArea:F3} m3 of wall collapsed)");
        bool outside = false;
        for (int i = 0; i < g.Height.Length; i++)
        {
            int x = i % g.Side, z = i / g.Side;
            bool inside = x >= dirty.X && z >= dirty.Z && x < dirty.EndX && z < dirty.EndZ;
            outside |= !inside && (g.Height[i] != before.Height[i] || g.TanCell[i] != before.TanCell[i]
                || g.Compaction[i] != before.Compaction[i] || g.LayerCount[i] != before.LayerCount[i]);
        }
        Check(!outside, "and nothing changed outside the part it says it changed");

        Console.WriteLine("sliding at speed");
        const int slideFrames = 20;
        var (slow, still) = Read(path);
        for (int frame = 1; frame <= slideFrames; frame++)
            SettleCore.Run(slow, ref still, out _, 4, 1.0 / 240.0, frame);
        double slid = MaxDiff(slow.Height, before.Height), all = MaxDiff(g.Height, before.Height);
        Check(slid > 0.02 && slid < all * 0.8, $"after {slideFrames} frames it is part of the way ({slid:F2} of {all:F2} m)");
        Check(still.HasArea, "and is still going");

        Console.WriteLine("speed");
        for (int run = 0; run < 3; run++)
        {
            var (timed, area) = Read(path);
            var watch = System.Diagnostics.Stopwatch.StartNew();
            passes = SettleCore.Run(timed, ref area, out _, 100000);
            if (run == 2)  // after the JIT has warmed up
                Console.WriteLine($"  {passes} passes over the 65x65 test plot in {watch.Elapsed.TotalMilliseconds:F1} ms");
        }
    }

    static void DigAndTip(string path)
    {
        Console.WriteLine("digging, tipping, rolling and striking off");
        var (g, _) = Read(path);
        var digging = new Digging(g);
        var random = new Random(4);
        double Any(double from, double to) => from + random.NextDouble() * (to - from);
        double was = g.SoilVolume(), moved = 0, worstCut = 0;
        bool above = false;
        // What is off the ground, as it was in the ground.
        var air = Vector256<double>.Zero;
        for (int k = 0; k < 4000; k++)
        {
            float x = (float)Any(-2, g.Cells + 2), z = (float)Any(-2, g.Cells + 2);
            double radius = Any(0.05, 1.0), most = Any(0.01, 0.5);
            int near = digging.Nearest(z) * g.Side + digging.Nearest(x);
            var dug = new Dug();
            switch (k % 5)
            {
                case 0:
                    dug = digging.Dig(x, z, radius, Any(0.0, 0.5), most);
                    break;
                case 1:
                    dug = digging.Carve(x, z, radius, g.Height[near] - Any(0.0, 0.5), most);
                    break;
                case 2:
                    var some = air * Any(0.0, 1.0);
                    air -= some;
                    digging.Deposit(x, z, radius, Vector256.Sum(some * g.Rules.Bulked), some * g.Rules.Bulked);
                    break;
                case 3:
                    digging.Press(x, z, radius, g.Height[near] - Any(0.0, 0.2), 0.6, 0.8, Any(0.0, 0.5), Any(0.0, 1.0), 0.1);
                    break;
                case 4:
                    var rect = new GridRect((int)x, (int)z, 8, 5).Intersect(g.Whole);
                    var columns = new int[rect.Area];
                    for (int c = 0; c < columns.Length; c++)
                        columns[c] = (rect.Z + c / Math.Max(rect.W, 1)) * g.Side + rect.X + c % Math.Max(rect.W, 1);
                    double[] downTo = new double[columns.Length];
                    float[] much = new float[columns.Length], pack = new float[columns.Length];
                    Array.Fill(downTo, g.Height[near] - 0.1);
                    Array.Fill(much, 0.05f);
                    Array.Fill(pack, 0.2f);
                    dug = digging.StrikeOff(rect, columns, downTo, much, pack, g.Height[near] + 0.1, most);
                    break;
            }
            air += dug.Soil / g.Rules.Bulked;
            moved += dug.Total;
            worstCut = Math.Max(worstCut, dug.Total / most);
            above |= dug.Solid > dug.Total + 1e-9;
            if (k % 40 == 39)
            {
                var all = g.Whole;
                SettleCore.Run(g, ref all, out _, 50);
            }
        }
        double drift = Math.Abs(g.SoilVolume() + Vector256.Sum(air) - was);
        Check(moved > 100.0 && drift < 2e-3, $"no soil made or lost ({drift:E1} of {moved:F0} m3 moved)");
        // What it takes can swell more than expected: rolled soil, or other ground than halfway
        // down the cut.
        Check(worstCut < 1.3 && !above, $"takes no more than it may, or hardly ({worstCut:F2} times)");
        double d = WorstColumn(g);
        Check(d < 1e-3, $"every column has what its layers have (to {d:E1} m)");
        bool deep = false;
        foreach (float h in g.Height) deep |= h < g.Rules.FloorHeight - 1e-4;
        Check(!deep, "and nothing goes through the floor");
    }

    static int Main(string[] args)
    {
        string path = args.Length > 0 ? args[0] : "/tmp/settle_fixture.bin";
        Settling(path);
        DigAndTip(path);
        if (failures == 0) Console.WriteLine("ALL TESTS PASSED");
        return failures > 0 ? 1 : 0;
    }
}
