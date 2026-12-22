// Pure C# core of the settling solver: no Godot types, so it can be unit
// tested with plain .NET (tests/csharp) as well as run inside the game via
// SettleSolver.cs. See DigTerrain._settle_step() in dig_terrain.gd for the
// algorithm and its reasoning; the arithmetic matches it (doubles for the
// maths, floats for storage), so both give the same piles.

namespace DiggerGame
{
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
        public double CompactedStrength;
        public double FloorHeight;
        public double Epsilon;
        public double CellSize;
        public double TopsoilDepth, GravelDepth, SandTop, SandBottom;
        public int Cells;
        /// <summary>Extra room each material takes up once dug (Soil.SWELL).</summary>
        public double[] Swell = new double[4];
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
        }
    }

    /// <summary>The terrain arrays for one window (row-major, Width wide).</summary>
    public class SettleWindow
    {
        public GridRect Rect;
        public float[] Height, Loose, LooseMat, Compaction, TanCell, Orig;
        public byte[] Grass, SandMask;
    }

    public static class SettleCore
    {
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
            };
        }

        /// <summary>
        /// Window indices of the cells inside dirty (grid coordinates) whose
        /// height, loose depth, slope limit, loose mix, compaction or grass differs from the
        /// Snapshot taken before Run.
        /// </summary>
        public static int[] Changed(SettleWindow win, GridRect dirty, SettleWindow before)
        {
            if (!dirty.HasArea)
                return System.Array.Empty<int>();
            float[] h0 = before.Height, l0 = before.Loose, t0 = before.TanCell, m0 = before.LooseMat;
            float[] c0 = before.Compaction;
            byte[] g0 = before.Grass;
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
                        || win.LooseMat[k * 4 + 2] != m0[k * 4 + 2] || win.LooseMat[k * 4 + 3] != m0[k * 4 + 3])
                        list.Add(k);
                }
            }
            return list.ToArray();
        }

        /// <summary>
        /// Runs up to maxPasses relaxation passes over active (grid coords) on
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
            double dAxis = p.CellSize, dDiag = p.CellSize * System.Math.Sqrt(2.0);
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
                        for (int k = 0; k < 4; k++)
                        {
                            int bx = x + Ox[k], bz = z + Oz[k];
                            if (bx < 0 || bx > cells || bz > cells)
                                continue;
                            int b = (bz - z0) * w + (bx - x0);
                            double dist = k >= 2 ? dDiag : dAxis;
                            int hi = a, lo = b;
                            double diff = (double)height[a] - height[b];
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
                            // Over-steep native face breaks off into loose material.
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
                                        loose[hi] = (float)(loose[hi] + c * (1.0 + gain));
                                        height[hi] = (float)(height[hi] + c * gain);
                                        looseMat[hi * 4 + mat] = (float)(looseMat[hi * 4 + mat] + c);
                                        grass[hi] = 0;
                                        UpdateTan(p, hi, loose, looseMat, compaction, tanCell);
                                        diff = (double)height[hi] - height[lo];
                                    }
                                }
                            }
                            // Loose material slides down to its angle of repose.
                            double limL = tanCell[hi] * dist;
                            if (diff > limL && loose[hi] > 0.0f)
                            {
                                double m = System.Math.Min((diff - limL) * 0.5, loose[hi]);
                                if (m > 0.0)
                                {
                                    moved = System.Math.Max(moved, m);
                                    m = System.Math.Min(m, limit);
                                    double f = m / loose[hi];
                                    // Whatever packing it had is lost on the way down.
                                    double gain = 0.0, room = 0.0, spare = 0.0;
                                    for (int q = 0; q < 4; q++)
                                    {
                                        double mv = looseMat[hi * 4 + q] * f;
                                        double sw = swell[q];
                                        room += looseMat[lo * 4 + q] * sw;
                                        spare += mv * sw;
                                        gain += mv * (1.0 + sw);
                                        looseMat[hi * 4 + q] = (float)(looseMat[hi * 4 + q] - mv);
                                        looseMat[lo * 4 + q] = (float)(looseMat[lo * 4 + q] + mv);
                                    }
                                    if (compaction[lo] > 0.0f)
                                        compaction[lo] = (float)(compaction[lo] * (room / (room + spare)));
                                    height[hi] = (float)(height[hi] - m);
                                    loose[hi] = (float)(loose[hi] - m);
                                    height[lo] = (float)(height[lo] + gain);
                                    loose[lo] = (float)(loose[lo] + gain);
                                    grass[lo] = 0;
                                    UpdateTan(p, lo, loose, looseMat, compaction, tanCell);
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
            return passes;
        }

        private static int MaterialAt(SettleParams p, float origH, byte sand, double y)
        {
            double depth = origH - y;
            if (depth < p.TopsoilDepth) return Topsoil;
            if (depth > p.GravelDepth) return Gravel;
            if (sand == 1 && depth > p.SandTop && depth < p.SandBottom) return Sand;
            return Clay;
        }

        /// <summary>Extra thickness a column's loose material has when fully loose.</summary>
        private static double SpareRoom(SettleParams p, int i, float[] looseMat)
        {
            double w = 0.0;
            for (int m = 0; m < 4; m++)
                w += looseMat[i * 4 + m] * p.Swell[m];
            return w;
        }

        private static void UpdateTan(SettleParams p, int i, float[] loose, float[] looseMat, float[] compaction,
            float[] tanCell)
        {
            if (loose[i] <= 1e-6)
            {
                tanCell[i] = (float)p.TanLoose[Topsoil];
                return;
            }
            double t = 0.0, acc = 0.0, accS = 0.0;
            for (int m = 0; m < 4; m++)
            {
                double v = looseMat[i * 4 + m];
                t += v;
                acc += p.TanLoose[m] * v;
                accS += p.TanSolid[m] * v;
            }
            if (t <= 0.0)
            {
                tanCell[i] = (float)p.TanLoose[Topsoil];
                return;
            }
            double c = compaction[i];
            tanCell[i] = (float)((acc + (accS * p.CompactedStrength - acc) * c) / t);
        }
    }
}
