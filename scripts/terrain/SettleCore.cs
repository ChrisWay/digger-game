// Pure C# core of the settling solver: no Godot types, so it can be unit
// tested with plain .NET (tests/csharp) as well as run inside the game via
// SettleSolver.cs. The maths is in doubles and the storage in floats.

using System.Runtime.Intrinsics;
using System.Runtime.Intrinsics.X86;

namespace DiggerGame
{
    using Mix = Vector256<double>;  // an amount of each material

    /// <summary>Integer rectangle in terrain grid coordinates (x, z).</summary>
    public struct GridRect
    {
        public int X, Z, W, H;
        public GridRect(int x, int z, int w, int h) { X = x; Z = z; W = w; H = h; }
        public int EndX => X + W;
        public int EndZ => Z + H;
        public bool HasArea => W > 0 && H > 0;
        public GridRect Merge(GridRect o)
        {
            int x0 = System.Math.Min(X, o.X), z0 = System.Math.Min(Z, o.Z);
            int x1 = System.Math.Max(EndX, o.EndX), z1 = System.Math.Max(EndZ, o.EndZ);
            return new GridRect(x0, z0, x1 - x0, z1 - z0);
        }
        public GridRect Grow(int by) => new GridRect(X - by, Z - by, W + 2 * by, H + 2 * by);
        public GridRect Intersect(GridRect o)
        {
            int x0 = System.Math.Max(X, o.X), z0 = System.Math.Max(Z, o.Z);
            int x1 = System.Math.Min(EndX, o.EndX), z1 = System.Math.Min(EndZ, o.EndZ);
            if (x1 <= x0 || z1 <= z0) return new GridRect();
            return new GridRect(x0, z0, x1 - x0, z1 - z0);
        }
    }

    /// <summary>Material and grid parameters, mirrored from DigTerrain.</summary>
    public class SettleParams
    {
        public double[] TanLoose = new double[4];
        public double[] TanSolid = new double[4];
        public double TanSolidMin;
        /// <summary>The gentlest slope anything can stand at (DigTerrain._tan_floor).</summary>
        public double TanMin;
        public double CompactedStrength;
        public double FloorHeight;
        public double Epsilon;
        public double CellSize;
        public double TopsoilDepth, GravelDepth, SandTop, SandBottom;
        public int Cells;
        /// <summary>Extra room each material takes up once dug (Soil.SWELL).</summary>
        public double[] Swell = new double[4];
        /// <summary>The same tables, to work on all four materials at once.</summary>
        public Mix SwellMix, TanLooseMix, TanSolidMix;
        /// <summary>See DigTerrain.slide_accel and the exports after it.</summary>
        public double SlideAccel, SlideStart, SlideMax, SlideLayer;
        public int SlideRestFrames;
        /// <summary>
        /// Sliding speed (m/s) and the frame each column last moved, for the
        /// whole terrain (not just the window), kept here between runs.
        /// </summary>
        public float[] SlideSpeed;
        public int[] SlideStamp;

        public void Finish()
        {
            int n = (Cells + 1) * (Cells + 1);
            if (SlideSpeed == null || SlideSpeed.Length != n)
            {
                SlideSpeed = new float[n];
                SlideStamp = new int[n];
                System.Array.Fill(SlideStamp, -SlideRestFrames - 1);
            }
            TanSolidMin = double.MaxValue;
            for (int m = 0; m < 4; m++)
                TanSolidMin = System.Math.Min(TanSolidMin, TanSolid[m]);
            TanMin = System.Math.Min(TanSolidMin, TanSolidMin * CompactedStrength);
            for (int m = 0; m < 4; m++)
                TanMin = System.Math.Min(TanMin, TanLoose[m]);
            SwellMix = Vector256.Create(Swell);
            TanLooseMix = Vector256.Create(TanLoose);
            TanSolidMix = Vector256.Create(TanSolid);
        }
    }

    /// <summary>The terrain arrays for one window (row-major, Width wide).</summary>
    public class SettleWindow
    {
        public GridRect Rect;
        public float[] Height, Loose, LooseMat, Compaction, TanCell, Orig;
        public byte[] Grass, SandMask;
        /// <summary>
        /// How many layers of loose material each column has on top of its
        /// lowest one, and what they are made of (DigTerrain.layers, layer_mat).
        /// </summary>
        public byte[] LayerCount;
        public float[] LayerMat;
    }

    public static class SettleCore
    {
        /// <summary>See DigTerrain.LAYERS, LAYER_THIN, LAYER_SAME and SLOPE_DEPTH.</summary>
        public const int Layers = 3;
        private const double LayerThin = 0.04, LayerSame = 0.15, SlopeDepth = 0.1;
        private const int Topsoil = 0, Clay = 1, Sand = 2, Gravel = 3;
        private static readonly int[] Ox = { 1, 0, 1, -1 };
        private static readonly int[] Oz = { 0, 1, 1, 1 };

        /// <summary>
        /// Copies of the per-cell values that settling can change, taken
        /// before a Run so Changed can tell which cells moved.
        /// </summary>
        public static SettleWindow Snapshot(SettleWindow win)
        {
            return new SettleWindow
            {
                Rect = win.Rect,
                Height = (float[])win.Height.Clone(), Loose = (float[])win.Loose.Clone(),
                TanCell = (float[])win.TanCell.Clone(), LooseMat = (float[])win.LooseMat.Clone(),
                Compaction = (float[])win.Compaction.Clone(), Grass = (byte[])win.Grass.Clone(),
                LayerCount = (byte[])win.LayerCount.Clone(), LayerMat = (float[])win.LayerMat.Clone(),
            };
        }

        /// <summary>
        /// Window indices of the cells inside dirty (grid coordinates) whose
        /// height, loose depth, slope limit, loose mix or its layers, compaction or grass differs from the
        /// Snapshot taken before Run.
        /// </summary>
        public static int[] Changed(SettleWindow win, GridRect dirty, SettleWindow before)
        {
            if (!dirty.HasArea)
                return System.Array.Empty<int>();
            float[] h0 = before.Height, l0 = before.Loose, t0 = before.TanCell, m0 = before.LooseMat;
            float[] c0 = before.Compaction;
            byte[] g0 = before.Grass, n0 = before.LayerCount;
            var list = new System.Collections.Generic.List<int>();
            int w = win.Rect.W;
            for (int z = dirty.Z; z < dirty.EndZ; z++)
            {
                int k = (z - win.Rect.Z) * w + (dirty.X - win.Rect.X);
                for (int x = 0; x < dirty.W; x++, k++)
                {
                    if (win.Height[k] != h0[k] || win.Loose[k] != l0[k] || win.TanCell[k] != t0[k]
                        || win.Compaction[k] != c0[k] || win.Grass[k] != g0[k]
                        || win.LooseMat[k * 4] != m0[k * 4] || win.LooseMat[k * 4 + 1] != m0[k * 4 + 1]
                        || win.LooseMat[k * 4 + 2] != m0[k * 4 + 2] || win.LooseMat[k * 4 + 3] != m0[k * 4 + 3]
                        || win.LayerCount[k] != n0[k] || LayersDiffer(win, before, k))
                        list.Add(k);
                }
            }
            return list.ToArray();
        }

        private static bool LayersDiffer(SettleWindow a, SettleWindow b, int k)
        {
            int at = k * Layers * 4;
            for (int q = 0; q < a.LayerCount[k] * 4; q++)
                if (a.LayerMat[at + q] != b.LayerMat[at + q])
                    return true;
            return false;
        }

        /// <summary>
        /// Settles the ground. In each relaxation pass every pair of neighbouring
        /// columns (4-way plus diagonals) is checked once, and any slope steeper
        /// than the allowed angle moves half the excess downhill, which conserves
        /// soil and converges without oscillating. The allowed angle comes from
        /// whatever is on the high side: its loose mix, or the native material in
        /// its face.
        ///
        /// With a dt soil can't move further than its sliding speed allows, and it
        /// speeds up for dt * maxPasses the first time it moves each frame (clock).
        ///
        /// Runs up to maxPasses passes over active (grid coords) on
        /// the window's arrays, in place. Stops early once at rest, or when the
        /// moving region reaches the window's edge (the caller cuts a new
        /// window). Returns the passes done; active is updated and dirty covers
        /// every cell that was written to. dt is the time each pass covers (0:
        /// slides are instant) and clock counts frames.
        /// </summary>
        public static int Run(SettleParams p, SettleWindow win, ref GridRect active, out GridRect dirty, int maxPasses,
            double dt = 0.0, int clock = 0)
        {
            int side = p.Cells + 1;
            var swell = p.Swell;
            var slideSpeed = p.SlideSpeed;
            var slideStamp = p.SlideStamp;
            double flux = p.SlideLayer / p.CellSize * dt;
            double gather = p.SlideAccel * dt * maxPasses;
            int cells = p.Cells;
            int w = win.Rect.W;
            int x0 = win.Rect.X, z0 = win.Rect.Z;
            var height = win.Height;
            var loose = win.Loose;
            var looseMat = win.LooseMat;
            var compaction = win.Compaction;
            var tanCell = win.TanCell;
            var grass = win.Grass;
            var layerCount = win.LayerCount;
            var swellMix = p.SwellMix;
            // Columns whose slope limit is out of date. Most change several times
            // before anything asks for it, and working it out is a big part of the job.
            var stale = new bool[w * win.Rect.H];
            double dAxis = p.CellSize, dDiag = p.CellSize * System.Math.Sqrt(2.0);
            // Below this slope nothing can move: no angle of repose is gentler.
            double quietAxis = p.TanMin * dAxis, quietDiag = p.TanMin * dDiag;
            var terrain = new GridRect(0, 0, cells + 1, cells + 1);
            // Where the active region may be without its pairs leaving the
            // window (a window edge on the terrain's edge limits nothing).
            int safeX0 = win.Rect.X == 0 ? 0 : win.Rect.X + 1;
            int safeZ0 = win.Rect.Z == 0 ? 0 : win.Rect.Z + 1;
            int safeX1 = win.Rect.EndX == cells + 1 ? cells + 1 : win.Rect.EndX - 1;
            int safeZ1 = win.Rect.EndZ == cells + 1 ? cells + 1 : win.Rect.EndZ - 1;
            dirty = new GridRect();
            int passes = 0;
            while (passes < maxPasses && active.HasArea)
            {
                if (active.X < safeX0 || active.Z < safeZ0 || active.EndX > safeX1 || active.EndZ > safeZ1)
                    break;
                passes++;
                int minx = cells + 1, minz = cells + 1, maxx = -1, maxz = -1;
                // Every cell written to, even by moves too small to keep the
                // region active: the caller copies these back.
                int tminx = cells + 1, tminz = cells + 1, tmaxx = -1, tmaxz = -1;
                for (int z = active.Z; z < active.EndZ; z++)
                {
                    for (int x = active.X; x < active.EndX; x++)
                    {
                        int a = (z - z0) * w + (x - x0);
                        // By far the most columns are at rest, with nothing around
                        // them steep enough to move: one look is enough.
                        if (x > 0 && x < cells && z < cells)
                        {
                            double h = height[a];
                            if (System.Math.Abs(h - height[a + 1]) <= quietAxis
                                && System.Math.Abs(h - height[a + w]) <= quietAxis
                                && System.Math.Abs(h - height[a + w + 1]) <= quietDiag
                                && System.Math.Abs(h - height[a + w - 1]) <= quietDiag)
                                continue;
                        }
                        for (int k = 0; k < 4; k++)
                        {
                            int bx = x + Ox[k], bz = z + Oz[k];
                            if (bx < 0 || bx > cells || bz > cells)
                                continue;
                            int b = (bz - z0) * w + (bx - x0);
                            double diff = (double)height[a] - height[b];
                            if (System.Math.Abs(diff) <= (k >= 2 ? quietDiag : quietAxis))
                                continue;
                            double dist = k >= 2 ? dDiag : dAxis;
                            int hi = a, lo = b;
                            if (diff < 0.0)
                            {
                                hi = b;
                                lo = a;
                                diff = -diff;
                            }
                            // Material on the move picks up speed; it starts from
                            // rest again once it has stood still for a while.
                            double limit = double.PositiveInfinity, speed = 0.0;
                            int gHi = 0, gLo = 0;
                            if (dt > 0.0)
                            {
                                int ga = z * side + x, gb = bz * side + bx;
                                gHi = hi == a ? ga : gb;
                                gLo = hi == a ? gb : ga;
                                int stamp = slideStamp[gHi];
                                speed = clock - stamp <= p.SlideRestFrames ? slideSpeed[gHi] : p.SlideStart;
                                if (stamp != clock)
                                    speed = System.Math.Min(speed + gather, p.SlideMax);
                                limit = speed * flux;
                            }
                            double moved = 0.0;
                            // Over-steep native ground breaks off and becomes loose.
                            // Only the exposed native face counts: a loose pile on top
                            // of flat ground doesn't make the ground under it collapse.
                            double solidTop = (double)height[hi] - loose[hi];
                            double face = solidTop - height[lo];
                            if (face > p.TanSolidMin * dist)
                            {
                                int mat = MaterialAt(p, win.Orig[hi], win.SandMask[hi], solidTop - 0.01);
                                double limS = p.TanSolid[mat] * dist;
                                if (face > limS)
                                {
                                    double c = System.Math.Min((face - limS) * 0.5,
                                        System.Math.Max(solidTop - p.FloorHeight, 0.0));
                                    if (c > p.Epsilon)
                                    {
                                        moved = c;
                                        // It bulks up as it breaks, so no faster than it can slide.
                                        double gain = swell[mat];
                                        c = System.Math.Min(c, limit / (1.0 + gain));
                                        if (compaction[hi] > 0.0f)
                                        {
                                            double room = SpareRoom(p, hi, looseMat);
                                            compaction[hi] = (float)(compaction[hi] * (room / (room + c * gain)));
                                        }
                                        PutBelow(win, hi, mat, c);
                                        loose[hi] = (float)(loose[hi] + c * (1.0 + gain));
                                        height[hi] = (float)(height[hi] + c * gain);
                                        grass[hi] = 0;
                                        stale[hi] = true;
                                        diff = (double)height[hi] - height[lo];
                                    }
                                }
                            }
                            // Loose material slides down to its angle of repose.
                            if (stale[hi])
                            {
                                UpdateTan(p, win, hi);
                                stale[hi] = false;
                            }
                            double limL = tanCell[hi] * dist;
                            if (diff > limL && loose[hi] > 0.0f)
                            {
                                double m = System.Math.Min((diff - limL) * 0.5, loose[hi]);
                                if (m > 0.0)
                                {
                                    moved = System.Math.Max(moved, m);
                                    m = System.Math.Min(m, limit);
                                    bool layered = layerCount[hi] > 0;
                                    var sliding = TakeTop(p, win, hi, m);
                                    // Whatever packing it had is lost on the way down.
                                    double spare = Vector256.Sum(sliding * swellMix);
                                    double gain = Vector256.Sum(sliding) + spare;
                                    double room = SpareRoom(p, lo, looseMat);
                                    PutOnTop(win, lo, sliding);
                                    if (compaction[lo] > 0.0f)
                                        compaction[lo] = (float)(compaction[lo] * (room / (room + spare)));
                                    height[hi] = (float)(height[hi] - m);
                                    loose[hi] = (float)(loose[hi] - m);
                                    if (layered)  // something else may be on top now
                                        stale[hi] = true;
                                    height[lo] = (float)(height[lo] + gain);
                                    loose[lo] = (float)(loose[lo] + gain);
                                    grass[lo] = 0;
                                    stale[lo] = true;
                                    // What it lands on is carried along.
                                    if (dt > 0.0 && (clock - slideStamp[gLo] > p.SlideRestFrames
                                        || slideSpeed[gLo] < speed))
                                    {
                                        slideSpeed[gLo] = (float)speed;
                                        slideStamp[gLo] = clock;
                                    }
                                }
                            }
                            if (moved > 0.0 && dt > 0.0)
                            {
                                slideSpeed[gHi] = (float)speed;
                                slideStamp[gHi] = clock;
                            }
                            if (moved > 0.0)
                            {
                                tminx = System.Math.Min(tminx, System.Math.Min(x, bx));
                                tmaxx = System.Math.Max(tmaxx, System.Math.Max(x, bx));
                                tminz = System.Math.Min(tminz, z);
                                tmaxz = System.Math.Max(tmaxz, bz);
                            }
                            if (moved > p.Epsilon)
                            {
                                minx = System.Math.Min(minx, System.Math.Min(x, bx));
                                maxx = System.Math.Max(maxx, System.Math.Max(x, bx));
                                minz = System.Math.Min(minz, z);
                                maxz = System.Math.Max(maxz, bz);
                            }
                        }
                    }
                }
                if (tmaxx >= 0)
                {
                    var touched = new GridRect(tminx, tminz, tmaxx - tminx + 1, tmaxz - tminz + 1);
                    dirty = dirty.HasArea ? dirty.Merge(touched) : touched;
                }
                if (maxx < 0)
                {
                    active = new GridRect();
                    break;
                }
                var changed = new GridRect(minx, minz, maxx - minx + 1, maxz - minz + 1);
                active = changed.Grow(1).Intersect(terrain);
            }
            for (int z = dirty.Z; z < dirty.EndZ; z++)
            {
                int i = (z - z0) * w + (dirty.X - x0);
                for (int x = 0; x < dirty.W; x++, i++)
                    if (stale[i])
                        UpdateTan(p, win, i);
            }
            return passes;
        }

        public static int MaterialAt(SettleParams p, float origH, byte sand, double y)
        {
            double depth = origH - y;
            if (depth < p.TopsoilDepth) return Topsoil;
            if (depth > p.GravelDepth) return Gravel;
            if (sand == 1 && depth > p.SandTop && depth < p.SandBottom) return Sand;
            return Clay;
        }

        /// <summary>The four numbers from i on.</summary>
        private static Mix Load(float[] from, int i)
        {
            var v = Vector128.LoadUnsafe(ref from[i]);
            if (Avx.IsSupported)
                return Avx.ConvertToVector256Double(v);
            var (low, high) = Vector128.Widen(v);
            return Vector256.Create(low, high);
        }

        private static void Store(float[] to, int i, Mix mix)
        {
            var v = Avx.IsSupported ? Avx.ConvertToVector128Single(mix)
                : Vector128.Narrow(mix.GetLower(), mix.GetUpper());
            v.StoreUnsafe(ref to[i]);
        }

        /// <summary>Extra thickness a column's loose material has when fully loose.</summary>
        private static double SpareRoom(SettleParams p, int i, float[] looseMat)
        {
            return Vector256.Sum(Load(looseMat, i * 4) * p.SwellMix);
        }

        // Layers of loose material. Digging and tipping have the same functions in
        // dig_terrain.gd, where they are explained; keep the two in step. Amounts
        // are thicknesses in the ground, by material.

        /// <summary>What layer k of column i is made of (0 = the lowest).</summary>
        private static Mix LayerMix(SettleWindow win, int i, int k)
        {
            if (k > 0)
                return Load(win.LayerMat, (i * Layers + k - 1) * 4);
            var mix = Load(win.LooseMat, i * 4);
            for (int j = 0; j < win.LayerCount[i]; j++)
                mix -= Load(win.LayerMat, (i * Layers + j) * 4);
            return Vector256.Max(mix, Mix.Zero);  // rounding
        }

        /// <summary>Takes the top t metres of loose material out of column i and returns what it was.</summary>
        private static Mix TakeTop(SettleParams p, SettleWindow win, int i, double t)
        {
            var looseMat = win.LooseMat;
            var layerMat = win.LayerMat;
            int i4 = i * 4;
            var there = Load(looseMat, i4);
            if (t >= win.Loose[i])
            {
                Store(looseMat, i4, Mix.Zero);
                win.LayerCount[i] = 0;
                return there;
            }
            if (win.LayerCount[i] == 0)
            {
                var part = there * (t / win.Loose[i]);
                Store(looseMat, i4, there - part);
                return part;
            }
            var puffed = Vector256.Create(1.0) + p.SwellMix * (1.0 - win.Compaction[i]);
            var taken = Mix.Zero;
            double left = t;
            while (win.LayerCount[i] > 0)
            {
                int b = (i * Layers + win.LayerCount[i] - 1) * 4;
                var layer = Load(layerMat, b);
                double thick = Vector256.Sum(layer * puffed);
                double f = thick <= left ? 1.0 : left / thick;
                var take = Vector256.Min(layer * f, there);
                there -= take;
                taken += take;
                Store(layerMat, b, layer - take);
                if (f < 1.0)
                {
                    Store(looseMat, i4, there);
                    return taken;
                }
                left -= thick;
                win.LayerCount[i]--;
            }
            double rest = Vector256.Sum(there * puffed);
            if (left > 0.0 && rest > 0.0)
            {
                var take = there * System.Math.Min(1.0, left / rest);
                there -= take;
                taken += take;
            }
            Store(looseMat, i4, there);
            return taken;
        }

        /// <summary>Lays add on top of column i, in the layer there or as one of its own.</summary>
        private static void PutOnTop(SettleWindow win, int i, Mix add)
        {
            var looseMat = win.LooseMat;
            var layerMat = win.LayerMat;
            int i4 = i * 4;
            if (win.Loose[i] <= 1e-6)
            {
                win.LayerCount[i] = 0;
                Store(looseMat, i4, Load(looseMat, i4) + add);
                return;
            }
            int n = win.LayerCount[i];
            var top = LayerMix(win, i, n);
            bool thin = Vector256.Sum(top) < LayerThin;
            bool joins = thin || Differ(top, add) < LayerSame;
            if (!joins && n == Layers)
            {
                MixClosest(win, i);
                n--;
            }
            Store(looseMat, i4, Load(looseMat, i4) + add);
            if (!joins)
            {
                Store(layerMat, (i * Layers + n) * 4, add);
                win.LayerCount[i] = (byte)(n + 1);
            }
            else if (n > 0)
            {
                top += add;
                Store(layerMat, (i * Layers + n - 1) * 4, top);
                // It may have become the same as the layer below.
                if (thin && Differ(top, LayerMix(win, i, n - 1)) < LayerSame)
                    MixLayers(win, i, n);
            }
        }

        /// <summary>Puts native ground that has broken up under the loose material in column i.</summary>
        private static void PutBelow(SettleWindow win, int i, int material, double amount)
        {
            if (win.Loose[i] <= 1e-6)
            {
                win.LayerCount[i] = 0;
            }
            else
            {
                var low = LayerMix(win, i, 0);
                double total = Vector256.Sum(low);
                if (total >= LayerThin && 1.0 - low[material] / total >= LayerSame)
                {
                    if (win.LayerCount[i] == Layers)
                    {
                        MixClosest(win, i);
                        low = LayerMix(win, i, 0);
                    }
                    int b = i * Layers * 4;
                    for (int q = win.LayerCount[i] * 4 - 1; q >= 0; q--)
                        win.LayerMat[b + q + 4] = win.LayerMat[b + q];
                    Store(win.LayerMat, b, low);
                    win.LayerCount[i]++;
                }
            }
            win.LooseMat[i * 4 + material] = (float)(win.LooseMat[i * 4 + material] + amount);
        }

        /// <summary>How different two mixes are: 0 the same, 1 nothing in common.</summary>
        private static double Differ(Mix a, Mix b)
        {
            double ta = Vector256.Sum(a), tb = Vector256.Sum(b);
            if (ta <= 0.0 || tb <= 0.0)
                return 0.0;
            return 0.5 * Vector256.Sum(Vector256.Abs(a * (1.0 / ta) - b * (1.0 / tb)));
        }

        /// <summary>Mixes layer k (1 or more) of column i into the one below it.</summary>
        private static void MixLayers(SettleWindow win, int i, int k)
        {
            var layerMat = win.LayerMat;
            int b = i * Layers * 4;
            if (k > 1)
                Store(layerMat, b + (k - 2) * 4, Load(layerMat, b + (k - 2) * 4) + Load(layerMat, b + (k - 1) * 4));
            for (int q = (k - 1) * 4; q < (win.LayerCount[i] - 1) * 4; q++)
                layerMat[b + q] = layerMat[b + q + 4];
            win.LayerCount[i]--;
        }

        /// <summary>Mixes the two neighbouring layers of column i where that changes least.</summary>
        private static void MixClosest(SettleWindow win, int i)
        {
            int best = 1;
            double least = double.PositiveInfinity;
            var under = LayerMix(win, i, 0);
            for (int k = 1; k <= win.LayerCount[i]; k++)
            {
                var over = LayerMix(win, i, k);
                double cost = Differ(under, over) * System.Math.Min(Vector256.Sum(under), Vector256.Sum(over));
                if (cost < least)
                {
                    least = cost;
                    best = k;
                }
                under = over;
            }
            MixLayers(win, i, best);
        }

        private static void UpdateTan(SettleParams p, SettleWindow win, int i)
        {
            var tanCell = win.TanCell;
            tanCell[i] = (float)p.TanLoose[Topsoil];
            if (win.Loose[i] <= 1e-6)
                return;
            double t = 0.0;
            var near = Mix.Zero;
            if (win.LayerCount[i] == 0)
            {
                near = Load(win.LooseMat, i * 4);
                t = Vector256.Sum(near);
            }
            else
            {
                // What is near the surface, where it slides.
                for (int k = win.LayerCount[i]; k >= 0; k--)
                {
                    var mix = LayerMix(win, i, k);
                    double thick = Vector256.Sum(mix);
                    if (thick <= 0.0)
                        continue;
                    double f = System.Math.Min(1.0, (SlopeDepth - t) / thick);
                    near += mix * f;
                    t += thick * f;
                    if (f < 1.0)
                        break;
                }
            }
            if (t <= 0.0)
                return;
            double acc = Vector256.Sum(near * p.TanLooseMix), accS = Vector256.Sum(near * p.TanSolidMix);
            double c = win.Compaction[i];
            tanCell[i] = (float)((acc + (accS * p.CompactedStrength - acc) * c) / t);
        }
    }
}
