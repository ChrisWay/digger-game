// The ground: a square grid of columns, what is in each of them, and how soil comes off
// and goes on one. Settling (SettleCore.cs), digging and tipping (Digging.cs) are built on
// this. No Godot types, so it can be tested with plain .NET (tests/csharp). The maths is in
// doubles and the storage in floats.

using System;
using System.Runtime.Intrinsics;
using System.Runtime.Intrinsics.X86;

namespace DiggerGame
{
    using Mix = Vector256<double>;  // an amount of each material

    /// <summary>Integer rectangle of columns (x, z).</summary>
    public struct GridRect
    {
        public int X, Z, W, H;
        public GridRect(int x, int z, int w, int h) { X = x; Z = z; W = w; H = h; }
        public int EndX => X + W;
        public int EndZ => Z + H;
        public int Area => W * H;
        public bool HasArea => W > 0 && H > 0;
        public GridRect Merge(GridRect o)
        {
            int x0 = Math.Min(X, o.X), z0 = Math.Min(Z, o.Z);
            int x1 = Math.Max(EndX, o.EndX), z1 = Math.Max(EndZ, o.EndZ);
            return new GridRect(x0, z0, x1 - x0, z1 - z0);
        }
        public GridRect Grow(int by) => new GridRect(X - by, Z - by, W + 2 * by, H + 2 * by);
        public GridRect Intersect(GridRect o)
        {
            int x0 = Math.Max(X, o.X), z0 = Math.Max(Z, o.Z);
            int x1 = Math.Min(EndX, o.EndX), z1 = Math.Min(EndZ, o.EndZ);
            if (x1 <= x0 || z1 <= z0) return new GridRect();
            return new GridRect(x0, z0, x1 - x0, z1 - z0);
        }
    }

    /// <summary>
    /// How the soils behave: the exports of DigTerrain (dig_terrain.gd) and the tables in Soil
    /// (soil.gd), where they are explained. Arrays are one number for each material.
    /// </summary>
    public class SoilRules
    {
        /// <summary>The steepest slope each material stands at now, loose and undisturbed.</summary>
        public double[] TanLoose = new double[4], TanSolid = new double[4];
        /// <summary>Extra room each material takes up once dug.</summary>
        public double[] Swell = new double[4];
        public double CompactedStrength, FloorHeight, Epsilon;
        public double TopsoilDepth, GravelDepth, SandTop, SandBottom;
        public double SinkDepth, SinkShare, CompactReach;
        public double SlideAccel, SlideStart, SlideMax, SlideLayer;
        public int SlideRestFrames;

        public double TanSolidMin { get; private set; }
        /// <summary>
        /// The gentlest slope anything can stand at (loose, compacted or native): steeper pairs
        /// might move, gentler ones can't.
        /// </summary>
        public double TanMin { get; private set; }
        /// <summary>The same tables, to work on all four materials at once.</summary>
        public Mix SwellMix { get; private set; }
        /// <summary>How thick a metre of ground of each material is once it is loose.</summary>
        public Mix Bulked { get; private set; }
        public Mix TanLooseMix { get; private set; }
        public Mix TanSolidMix { get; private set; }

        /// <summary>Call this when any of the above has changed.</summary>
        public void Finish()
        {
            TanSolidMin = double.MaxValue;
            foreach (double t in TanSolid)
                TanSolidMin = Math.Min(TanSolidMin, t);
            TanMin = Math.Min(TanSolidMin, TanSolidMin * CompactedStrength);
            foreach (double t in TanLoose)
                TanMin = Math.Min(TanMin, t);
            SwellMix = Vector256.Create(Swell);
            Bulked = Vector256.Create(1.0) + SwellMix;
            TanLooseMix = Vector256.Create(TanLoose);
            TanSolidMix = Vector256.Create(TanSolid);
        }
    }

    /// <summary>What came off a column: thicknesses of loose soil (m).</summary>
    public struct Spoil
    {
        public Mix Soil;
        /// <summary>How much of it was undisturbed ground.</summary>
        public double Solid;
    }

    public class SoilGrid
    {
        public const int Topsoil = 0, Clay = 1, Sand = 2, Gravel = 3;
        /// <summary>
        /// Layers a column can have on top of its lowest one. When it needs more, the two that
        /// differ least are mixed.
        /// </summary>
        public const int Layers = 3;
        // A layer thinner than this (m) mixes with what lands on it, and soil whose mix differs
        // less than LayerSame (0 same, 1 nothing in common) from the layer it lands on becomes
        // part of it. GUESSES.
        private const double LayerThin = 0.04, LayerSame = 0.15;
        // The slope loose soil stands at depends on what is this close to the surface (m, as it
        // was in the ground).
        private const double SlopeDepth = 0.1;
        // Loose soil thinner than this (m) is none at all.
        private const double Trace = 1e-6;

        public readonly SoilRules Rules;
        public readonly int Cells;
        /// <summary>Columns along each side: one more than there are cells.</summary>
        public readonly int Side;
        public readonly double CellSize;

        // One number for each column, [z * Side + x].

        /// <summary>Height of the surface, and how much of that is loose material (m).</summary>
        public readonly float[] Height, Loose;
        /// <summary>
        /// Loose material by material, [i * 4 + m], as the thickness it had in the ground. It
        /// takes up more room than that while loose: Loose[i] is always the sum of
        /// LooseMat[i * 4 + m] * (1 + Swell[m] * (1 - Compaction[i])).
        /// </summary>
        public readonly float[] LooseMat;
        /// <summary>
        /// Layers of loose material in each column on top of the lowest one, 0 to Layers. What
        /// was tipped last is on top.
        /// </summary>
        public readonly byte[] LayerCount;
        /// <summary>
        /// What each of those layers is made of, [(i * Layers + k) * 4 + m] with k = 0 the lowest
        /// of them, measured like LooseMat. That has the whole column, so the lowest layer is
        /// what is left of it after all of these. Only the first LayerCount[i] of a column mean
        /// anything.
        /// </summary>
        public readonly float[] LayerMat;
        /// <summary>
        /// How well the loose material has been rolled, 0..1. Compacted fill stands steeper,
        /// doesn't rut, and takes up no more room than it did in the ground.
        /// </summary>
        public readonly float[] Compaction;
        /// <summary>1 = untouched topsoil (drawn green).</summary>
        public readonly byte[] Grass;
        /// <summary>The surface before anything was dug, for the strata.</summary>
        public readonly float[] Orig;
        /// <summary>1 = there is a pocket of sand under this column.</summary>
        public readonly byte[] SandMask;
        /// <summary>The steepest slope the loose material stands at, from its mix.</summary>
        public readonly float[] TanCell;
        /// <summary>Sliding speed (m/s) and the frame each column last moved.</summary>
        public readonly float[] SlideSpeed;
        public readonly int[] SlideStamp;
        /// <summary>Room for SettleCore to note things in. All false between runs.</summary>
        public readonly bool[] Stale;

        /// <summary>Told which columns were dug, tipped on or pressed.</summary>
        public Action<GridRect> Touched;

        public SoilGrid(SoilRules rules, int cells, double cellSize)
        {
            Rules = rules;
            Cells = cells;
            Side = cells + 1;
            CellSize = cellSize;
            int n = Side * Side;
            Height = new float[n];
            Loose = new float[n];
            LooseMat = new float[n * 4];
            LayerCount = new byte[n];
            LayerMat = new float[n * Layers * 4];
            Compaction = new float[n];
            Grass = new byte[n];
            Orig = new float[n];
            SandMask = new byte[n];
            TanCell = new float[n];
            SlideSpeed = new float[n];
            SlideStamp = new int[n];
            Array.Fill(SlideStamp, -1000000);
            Stale = new bool[n];
        }

        public GridRect Whole => new GridRect(0, 0, Side, Side);

        public double CellArea => CellSize * CellSize;

        /// <summary>Undisturbed ground up to Height everywhere, under grass.</summary>
        public void Restart()
        {
            Array.Copy(Height, Orig, Height.Length);
            Array.Clear(Loose);
            Array.Clear(LooseMat);
            // Not LayerMat, which means nothing past LayerCount: clearing it would only make the
            // system find real memory for all of it.
            Array.Clear(LayerCount);
            Array.Clear(Compaction);
            Array.Fill(Grass, (byte)1);
            Array.Fill(TanCell, (float)Rules.TanLoose[Topsoil]);
        }

        /// <summary>
        /// Takes over the ground of a grid with cells twice as wide. Every other column is one of
        /// its columns. Those in between are the average of the columns next to them, so the surface
        /// stays where it was drawn, slopes are as steep as they were, and no soil is made or lost.
        /// </summary>
        public void TakeOver(SoilGrid wide)
        {
            if (Cells != wide.Cells * 2)
                throw new ArgumentException("The cells have to be half as wide");
            Span<int> from = stackalloc int[4];
            for (int z = 0; z < Side; z++)
            {
                for (int x = 0; x < Side; x++)
                {
                    int count = 0;
                    for (int fz = z / 2; fz <= (z + 1) / 2; fz++)
                        for (int fx = x / 2; fx <= (x + 1) / 2; fx++)
                            from[count++] = fz * wide.Side + fx;
                    Average(z * Side + x, wide, from[..count]);
                }
            }
        }

        /// <summary>Makes column i the average of the columns from in another grid.</summary>
        private void Average(int i, SoilGrid other, ReadOnlySpan<int> from)
        {
            double share = 1.0 / from.Length;
            double height = 0.0, orig = 0.0, loose = 0.0, compaction = 0.0, tan = 0.0;
            byte grass = 1;
            foreach (int f in from)
            {
                height += other.Height[f] * share;
                orig += other.Orig[f] * share;
                loose += other.Loose[f] * share;
                compaction += other.Compaction[f] * share;
                tan += other.TanCell[f] * share;
                grass = Math.Min(grass, other.Grass[f]);
            }
            Height[i] = (float)height;
            Orig[i] = (float)orig;
            Loose[i] = 0f;
            Compaction[i] = (float)compaction;
            TanCell[i] = (float)tan;
            Grass[i] = grass;
            SandMask[i] = other.SandMask[from[0]];
            LayerCount[i] = 0;
            Store(LooseMat, i * 4, Mix.Zero);
            if (loose <= 0.0)
                return;
            if (from.Length == 1)
            {
                int f = from[0];
                Array.Copy(other.LooseMat, f * 4, LooseMat, i * 4, 4);
                Array.Copy(other.LayerMat, f * Layers * 4, LayerMat, i * Layers * 4, other.LayerCount[f] * 4);
                LayerCount[i] = other.LayerCount[f];
                Loose[i] = other.Loose[f];
                return;
            }
            // Lays all of their layers on top of each other, the deepest first, and then takes only
            // a share of that. Those of the same soil become one again.
            Span<double> deep = stackalloc double[from.Length * (Layers + 1)];
            Span<Mix> soil = stackalloc Mix[deep.Length];
            int count = 0;
            foreach (int f in from)
            {
                var puffed = other.Puffed(f);
                double above = 0.0;
                for (int k = other.LayerCount[f]; k >= 0 && other.Loose[f] > 0f; k--)
                {
                    var layer = other.LayerMix(f, k);
                    double thick = Vector256.Sum(layer * puffed);
                    soil[count] = layer;
                    deep[count++] = -(above + thick * 0.5);
                    above += thick;
                }
            }
            deep[..count].Sort(soil[..count]);
            foreach (var layer in soil[..count])
            {
                PutOnTop(i, layer);
                Loose[i] = 1f;  // there is some now
            }
            Store(LooseMat, i * 4, Load(LooseMat, i * 4) * share);
            for (int k = 0; k < LayerCount[i]; k++)
                Store(LayerMat, (i * Layers + k) * 4, Load(LayerMat, (i * Layers + k) * 4) * share);
            // Packed just as well as it takes to be as thick as their average.
            double thin = Vector256.Sum(Load(LooseMat, i * 4)), spare = SpareRoom(i);
            if (spare > 0.0)
                Compaction[i] = (float)Math.Clamp(1.0 - (loose - thin) / spare, 0.0, 1.0);
            Loose[i] = (float)(thin + spare * (1.0 - Compaction[i]));
        }

        /// <summary>
        /// Undisturbed material at height y in column i: topsoil over clay, with gravel deep down
        /// and pockets of sand.
        /// </summary>
        public int MaterialAt(int i, double y)
        {
            double depth = Orig[i] - y;
            if (depth < Rules.TopsoilDepth) return Topsoil;
            if (depth > Rules.GravelDepth) return Gravel;
            if (SandMask[i] == 1 && depth > Rules.SandTop && depth < Rules.SandBottom) return Sand;
            return Clay;
        }

        /// <summary>The undisturbed material that is nearest to the surface in column i.</summary>
        public int NativeUnder(int i) => MaterialAt(i, (double)Height[i] - Loose[i] - 0.01);

        /// <summary>
        /// Height a track or tyre settles to in column i: loose material gives way under it.
        /// </summary>
        public double Firm(int i) => Height[i]
            - Math.Min(Loose[i], Rules.SinkDepth) * Rules.SinkShare * (1.0 - Compaction[i]);

        // Loose material and its layers. Amounts are thicknesses in the ground, by material.

        /// <summary>The four numbers from i on.</summary>
        public static Mix Load(float[] from, int i)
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

        /// <summary>
        /// Extra thickness the loose material in column i has when it is fully loose, over what
        /// it had in the ground.
        /// </summary>
        public double SpareRoom(int i) => Vector256.Sum(Load(LooseMat, i * 4) * Rules.SwellMix);

        /// <summary>How much thicker than in the ground the soil in column i is now.</summary>
        private Mix Puffed(int i) => Vector256.Create(1.0) + Rules.SwellMix * (1.0 - Compaction[i]);

        /// <summary>
        /// What layer k of the loose material in column i is made of: 0 is the lowest and
        /// LayerCount[i] the one on top.
        /// </summary>
        public Mix LayerMix(int i, int k)
        {
            if (k > 0)
                return Load(LayerMat, (i * Layers + k - 1) * 4);
            var mix = Load(LooseMat, i * 4);
            for (int j = 0; j < LayerCount[i]; j++)
                mix -= Load(LayerMat, (i * Layers + j) * 4);
            return Vector256.Max(mix, Mix.Zero);  // rounding
        }

        /// <summary>
        /// Takes the top t metres of loose material out of LooseMat and LayerMat in column i and
        /// returns what it was. The caller lowers Loose and Height.
        /// </summary>
        public Mix TakeTop(int i, double t)
        {
            int i4 = i * 4;
            var there = Load(LooseMat, i4);
            if (t >= Loose[i])
            {
                Store(LooseMat, i4, Mix.Zero);
                LayerCount[i] = 0;
                return there;
            }
            if (LayerCount[i] == 0)
            {
                var part = there * (t / Loose[i]);
                Store(LooseMat, i4, there - part);
                return part;
            }
            var puffed = Puffed(i);
            var taken = Mix.Zero;
            double left = t;
            while (LayerCount[i] > 0)
            {
                int b = (i * Layers + LayerCount[i] - 1) * 4;
                var layer = Load(LayerMat, b);
                double thick = Vector256.Sum(layer * puffed);
                double f = thick <= left ? 1.0 : left / thick;
                var take = Vector256.Min(layer * f, there);
                there -= take;
                taken += take;
                Store(LayerMat, b, layer - take);
                if (f < 1.0)
                {
                    Store(LooseMat, i4, there);
                    return taken;
                }
                left -= thick;
                LayerCount[i]--;
            }
            double rest = Vector256.Sum(there * puffed);
            if (left > 0.0 && rest > 0.0)
            {
                var take = there * Math.Min(1.0, left / rest);
                there -= take;
                taken += take;
            }
            Store(LooseMat, i4, there);
            return taken;
        }

        /// <summary>
        /// Lays add on top of the loose material in column i: as part of the layer there if it is
        /// much the same soil, or if that is only a thin skim, and otherwise as a layer of its
        /// own. The caller raises Loose and Height afterwards.
        /// </summary>
        public void PutOnTop(int i, Mix add)
        {
            int i4 = i * 4;
            if (Loose[i] <= Trace)
            {
                LayerCount[i] = 0;
                Store(LooseMat, i4, Load(LooseMat, i4) + add);
                return;
            }
            int n = LayerCount[i];
            var top = LayerMix(i, n);
            bool thin = Vector256.Sum(top) < LayerThin;
            bool joins = thin || Differ(top, add) < LayerSame;
            if (!joins && n == Layers)
            {
                MixClosest(i);
                n--;
            }
            Store(LooseMat, i4, Load(LooseMat, i4) + add);
            if (!joins)
            {
                Store(LayerMat, (i * Layers + n) * 4, add);
                LayerCount[i] = (byte)(n + 1);
            }
            else if (n > 0)
            {
                top += add;
                Store(LayerMat, (i * Layers + n - 1) * 4, top);
                // It may have become the same as the layer below.
                if (thin && Differ(top, LayerMix(i, n - 1)) < LayerSame)
                    MixLayers(i, n);
            }
        }

        /// <summary>
        /// Puts native ground that has broken up under the loose material in column i. The caller
        /// raises Loose and Height afterwards.
        /// </summary>
        public void PutBelow(int i, int material, double amount)
        {
            if (Loose[i] <= Trace)
            {
                LayerCount[i] = 0;
            }
            else
            {
                var low = LayerMix(i, 0);
                double total = Vector256.Sum(low);
                if (total >= LayerThin && 1.0 - low[material] / total >= LayerSame)
                {
                    if (LayerCount[i] == Layers)
                    {
                        MixClosest(i);
                        low = LayerMix(i, 0);
                    }
                    int b = i * Layers * 4;
                    for (int q = LayerCount[i] * 4 - 1; q >= 0; q--)
                        LayerMat[b + q + 4] = LayerMat[b + q];
                    Store(LayerMat, b, low);
                    LayerCount[i]++;
                }
            }
            LooseMat[i * 4 + material] = (float)(LooseMat[i * 4 + material] + amount);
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
        private void MixLayers(int i, int k)
        {
            int b = i * Layers * 4;
            if (k > 1)
                Store(LayerMat, b + (k - 2) * 4, Load(LayerMat, b + (k - 2) * 4) + Load(LayerMat, b + (k - 1) * 4));
            for (int q = (k - 1) * 4; q < (LayerCount[i] - 1) * 4; q++)
                LayerMat[b + q] = LayerMat[b + q + 4];
            LayerCount[i]--;
        }

        /// <summary>
        /// Mixes the two neighbouring layers of column i where that changes least: a thin one, or
        /// two that are much alike.
        /// </summary>
        private void MixClosest(int i)
        {
            int best = 1;
            double least = double.PositiveInfinity;
            var under = LayerMix(i, 0);
            for (int k = 1; k <= LayerCount[i]; k++)
            {
                var over = LayerMix(i, k);
                double cost = Differ(under, over) * Math.Min(Vector256.Sum(under), Vector256.Sum(over));
                if (cost < least)
                {
                    least = cost;
                    best = k;
                }
                under = over;
            }
            MixLayers(i, best);
        }

        /// <summary>Works out TanCell[i] again after the loose material there has changed.</summary>
        public void UpdateTan(int i)
        {
            TanCell[i] = (float)Rules.TanLoose[Topsoil];
            if (Loose[i] <= Trace)
                return;
            double t = 0.0;
            var near = Mix.Zero;
            if (LayerCount[i] == 0)
            {
                near = Load(LooseMat, i * 4);
                t = Vector256.Sum(near);
            }
            else
            {
                // What is near the surface, where it slides.
                for (int k = LayerCount[i]; k >= 0; k--)
                {
                    var mix = LayerMix(i, k);
                    double thick = Vector256.Sum(mix);
                    if (thick <= 0.0)
                        continue;
                    double f = Math.Min(1.0, (SlopeDepth - t) / thick);
                    near += mix * f;
                    t += thick * f;
                    if (f < 1.0)
                        break;
                }
            }
            if (t <= 0.0)
                return;
            // Well-rolled fill behaves almost like undisturbed ground.
            double acc = Vector256.Sum(near * Rules.TanLooseMix), accS = Vector256.Sum(near * Rules.TanSolidMix);
            double c = Compaction[i];
            TanCell[i] = (float)((acc + (accS * Rules.CompactedStrength - acc) * c) / t);
        }

        // Whole columns.

        /// <summary>
        /// Packs the loose material in column i to compaction to (0..1), squeezing out the room it
        /// gained when it was dug.
        /// </summary>
        public void Compact(int i, double to)
        {
            to = Math.Clamp(to, 0.0, 1.0);
            double squeeze = (to - Compaction[i]) * SpareRoom(i);
            Compaction[i] = (float)to;
            Loose[i] = (float)(Loose[i] - squeeze);
            Height[i] = (float)(Height[i] - squeeze);
            UpdateTan(i);
        }

        /// <summary>
        /// Lays loose soil on column i that is add thick: what it was in the ground, by material.
        /// </summary>
        public void Put(int i, Mix add)
        {
            double spare = Vector256.Sum(add * Rules.SwellMix);
            double thick = Vector256.Sum(add) + spare;
            if (Compaction[i] > 0f)  // fresh spoil is uncompacted
            {
                double room = SpareRoom(i);
                Compaction[i] = (float)(Compaction[i] * (room / (room + spare)));
            }
            PutOnTop(i, add);
            Height[i] = (float)(Height[i] + thick);
            Loose[i] = (float)(Loose[i] + thick);
            Grass[i] = 0;
            UpdateTan(i);
        }

        /// <summary>
        /// Thickness of loose soil that taking t metres off the top of column i gives.
        /// </summary>
        public double LooseYield(int i, double t)
        {
            double fromLoose = Math.Min(t, Loose[i]), result = 0.0;
            if (fromLoose > 0.0 && Compaction[i] <= 0f)
            {
                result = fromLoose;
            }
            else if (fromLoose > 0.0)
            {
                double left = fromLoose;
                var puffed = Puffed(i);
                for (int k = LayerCount[i]; k >= 0; k--)
                {
                    var mix = LayerMix(i, k);
                    double thick = Vector256.Sum(mix * puffed), bulked = Vector256.Sum(mix * Rules.Bulked);
                    if (thick >= left)
                    {
                        result += bulked * left / thick;
                        break;
                    }
                    result += bulked;
                    left -= thick;
                }
            }
            double fromSolid = t - fromLoose;
            if (fromSolid > 0.0)
                result += fromSolid * (1.0 + Rules.Swell[MaterialAt(i, Height[i] - fromLoose - fromSolid * 0.5)]);
            return result;
        }

        /// <summary>
        /// Takes t metres off the top of column i: loose first, layer by layer, then native ground.
        /// </summary>
        public Spoil Remove(int i, double t)
        {
            var came = new Spoil();
            double fromLoose = Math.Min(t, Loose[i]);
            if (fromLoose > 0.0)
            {
                came.Soil = TakeTop(i, fromLoose) * Rules.Bulked;
                Loose[i] = (float)(Loose[i] - fromLoose);
                if (Loose[i] <= Trace)
                {
                    Compaction[i] = 0f;
                    LayerCount[i] = 0;
                }
            }
            double fromSolid = t - fromLoose;
            if (fromSolid > 0.0)
            {
                int m = MaterialAt(i, Height[i] - fromLoose - fromSolid * 0.5);
                came.Solid = fromSolid * (1.0 + Rules.Swell[m]);
                came.Soil = came.Soil.WithElement(m, came.Soil[m] + came.Solid);
            }
            Height[i] = (float)(Height[i] - t);
            Grass[i] = 0;
            UpdateTan(i);
            return came;
        }

        // Totals, for tests and the panels.

        /// <summary>Volume (m^3) under the surface, down to the floor.</summary>
        public double TotalVolume()
        {
            double sum = 0.0;
            foreach (float h in Height)
                sum += h - Rules.FloorHeight;
            return sum * CellArea;
        }

        /// <summary>Amount of soil above the floor, as the volume it takes up undisturbed.</summary>
        public double SoilVolume()
        {
            double sum = 0.0;
            for (int i = 0; i < Height.Length; i++)
            {
                if (Loose[i] > 0f)
                    sum += Vector256.Sum(Load(LooseMat, i * 4)) - Loose[i];
            }
            return TotalVolume() + sum * CellArea;
        }

        /// <summary>Volume of each material dug or tipped, as loose soil.</summary>
        public Mix LooseVolumes()
        {
            var sum = Mix.Zero;
            for (int i = 0; i < Loose.Length; i++)
                sum += Load(LooseMat, i * 4);
            return sum * Rules.Bulked * CellArea;
        }
    }
}
