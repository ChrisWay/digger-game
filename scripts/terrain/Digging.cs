// Taking soil out of the ground, putting it down and pressing on it. DigTerrain (dig_terrain.gd)
// has what each of these is for. No Godot types, like SoilGrid.cs.
//
// Places are in columns (x, z), radii and heights in metres, heights from the grid's own zero.

using System;
using System.Collections.Generic;
using System.Runtime.Intrinsics;

namespace DiggerGame
{
    /// <summary>What came out of the ground, as volumes of loose soil (m^3).</summary>
    public struct Dug
    {
        public Vector256<double> Soil;
        /// <summary>How much of it was undisturbed ground.</summary>
        public double Solid;
        public double Total => Vector256.Sum(Soil);
    }

    public class Digging
    {
        // The eight ways a clump can roll.
        private static readonly int[] Ox = { 1, -1, 0, 0, 1, 1, -1, -1 };
        private static readonly int[] Oz = { 0, 0, 1, -1, 1, -1, 1, -1 };
        // Less than this (m) isn't worth taking off a column that is pressed or struck off.
        private const double Skim = 1e-4;

        private readonly SoilGrid _g;
        // Columns, and how much of each: what a cut takes off, or its share of what is tipped.
        private readonly List<(int Column, double Amount)> _spots = new List<(int, double)>();

        public Digging(SoilGrid grid) { _g = grid; }

        /// <summary>
        /// Removes up to depth metres in a soft circle, no more than maxVolume altogether.
        /// </summary>
        public Dug Dig(float cx, float cz, double radius, double depth, double maxVolume)
        {
            double r = radius / _g.CellSize;
            var rect = CircleRect(cx, cz, r);
            _spots.Clear();
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                for (int x = rect.X; x < rect.EndX; x++)
                {
                    int i = z * _g.Side + x;
                    double t = Math.Min(depth * Falloff(Distance(x, z, cx, cz), r), _g.Height[i] - _g.Rules.FloorHeight);
                    if (t > 0.0)
                        _spots.Add((i, t));
                }
            }
            return TakeSpots(rect, maxVolume);
        }

        /// <summary>
        /// Removes everything above a bowl whose lowest point is target, no more than maxVolume
        /// altogether.
        /// </summary>
        public Dug Carve(float cx, float cz, double radius, double target, double maxVolume)
        {
            double r = Math.Max(radius / _g.CellSize, 0.75);
            var rect = CircleRect(cx, cz, r);
            _spots.Clear();
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                for (int x = rect.X; x < rect.EndX; x++)
                {
                    double d = Distance(x, z, cx, cz) / r;
                    if (d >= 1.0)
                        continue;
                    int i = z * _g.Side + x;
                    double t = _g.Height[i] - Math.Max(target + d * d * radius, _g.Rules.FloorHeight);
                    if (t > 0.0)
                        _spots.Add((i, t));
                }
            }
            return TakeSpots(rect, maxVolume);
        }

        /// <summary>
        /// Takes the thicknesses in _spots off their columns, or the same share of each if that
        /// would be more than maxVolume.
        /// </summary>
        private Dug TakeSpots(GridRect rect, double maxVolume)
        {
            var dug = new Dug();
            double want = 0.0;
            foreach (var (i, t) in _spots)
                want += _g.LooseYield(i, t);
            want *= _g.CellArea;
            if (want <= 0.0)
                return dug;
            double share = Math.Min(1.0, maxVolume / want);
            foreach (var (i, t) in _spots)
                Take(i, t * share, ref dug);
            _g.Touched?.Invoke(rect);
            return dug;
        }

        private void Take(int i, double t, ref Dug dug)
        {
            var came = _g.Remove(i, t);
            dug.Soil += came.Soil * _g.CellArea;
            dug.Solid += came.Solid * _g.CellArea;
        }

        /// <summary>
        /// Drops a volume of loose soil in a soft mound, mixed like mix (at any scale; topsoil if
        /// there is nothing in it).
        /// </summary>
        public void Deposit(float cx, float cz, double radius, double volume, Vector256<double> mix)
        {
            double all = Vector256.Sum(mix);
            if (all <= 0.0)
            {
                mix = Vector256.CreateScalar(1.0);
                all = 1.0;
            }
            double r = Math.Max(radius / _g.CellSize, 0.75);
            var rect = CircleRect(cx, cz, r);
            _spots.Clear();
            double total = 0.0;
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                for (int x = rect.X; x < rect.EndX; x++)
                {
                    double w = Falloff(Distance(x, z, cx, cz), r);
                    if (w <= 0.0)
                        continue;
                    _spots.Add((z * _g.Side + x, w));
                    total += w;
                }
            }
            if (total <= 0.0)
            {
                // Fell outside the map; drop it on the nearest column instead.
                int x = Nearest(cx), z = Nearest(cz);
                _spots.Add((z * _g.Side + x, 1.0));
                total = 1.0;
                rect = new GridRect(x, z, 1, 1);
            }
            // What a metre of the loose soil was in the ground, by material.
            var solid = mix / _g.Rules.Bulked * (1.0 / all);
            double thick = volume / _g.CellArea / total;
            foreach (var (i, w) in _spots)
                _g.Put(i, solid * (thick * w));
            _g.Touched?.Invoke(rect);
        }

        /// <summary>
        /// A track or tyre pressing loose soil down to target. Its left and right are (sideX,
        /// sideZ) and the other way (a unit vector), where what it displaces goes. Returns the
        /// volume displaced.
        /// </summary>
        public double Press(float cx, float cz, double radius, double target, double sideX, double sideZ,
            double compact, double displace, double most)
        {
            double r = Math.Max(radius / _g.CellSize, 0.75);
            var rect = CircleRect(cx, cz, r);
            var dug = new Dug();
            bool packed = false;
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                for (int x = rect.X; x < rect.EndX; x++)
                {
                    int i = z * _g.Side + x;
                    if (_g.Loose[i] <= Skim || Distance(x, z, cx, cz) >= r)
                        continue;
                    // Only columns the contact actually bears on get compacted.
                    if (_g.Height[i] > target - 0.05)
                        packed |= Pack(i, compact);
                    // Rolled material carries the load instead of being shoved aside.
                    double t = Math.Min(Math.Min(_g.Height[i] - target, _g.Loose[i]), most)
                        * (1.0 - _g.Compaction[i]) * displace;
                    if (t > Skim)
                        Take(i, t, ref dug);
                }
            }
            double total = dug.Total;
            if (packed || total > 0.0)
                _g.Touched?.Invoke(rect);
            if (total <= 0.0)
                return 0.0;
            double away = radius / _g.CellSize + 2.0;
            foreach (double way in stackalloc[] { away, -away })
                Deposit((float)(cx + sideX * way), (float)(cz + sideZ * way), radius * 0.6, total * 0.5, dug.Soil);
            return total;
        }

        /// <summary>
        /// Adds amount to the compaction of column i, less where the loose soil is deep. Returns
        /// whether there was anything to pack.
        /// </summary>
        private bool Pack(int i, double amount)
        {
            if (amount <= 0.0 || _g.Compaction[i] >= 1f)
                return false;
            _g.Compact(i, _g.Compaction[i] + amount * Math.Min(1.0, _g.Rules.CompactReach / _g.Loose[i]));
            return true;
        }

        /// <summary>
        /// Takes the loose soil off the top of each of columns (all inside rect) that stands above
        /// its downTo, no more than its most metres, after packing it by its pack. Columns that
        /// don't reach over are cleared whatever their most. Takes at most limit m^3 altogether, a
        /// share of it from each.
        /// </summary>
        public Dug StrikeOff(GridRect rect, int[] columns, double[] downTo, float[] most, float[] pack, double over,
            double limit)
        {
            _spots.Clear();
            double wanted = 0.0;
            bool packed = false;
            for (int k = 0; k < columns.Length; k++)
            {
                int i = columns[k];
                if (_g.Loose[i] <= Skim)
                    continue;
                if (_g.Height[i] > downTo[k] - 0.005)
                    packed |= Pack(i, pack[k]);
                double t = Math.Min(_g.Height[i] - downTo[k], _g.Loose[i]);
                if (_g.Height[i] > over)
                    t = Math.Min(t, most[k]);
                if (t <= 0.0)
                    continue;
                _spots.Add((i, t));
                wanted += t;
            }
            double share = Math.Min(1.0, limit / Math.Max(wanted * _g.CellArea, 1e-9));
            var dug = new Dug();
            foreach (var (i, t) in _spots)
            {
                if (t * share > Skim)
                    Take(i, t * share, ref dug);
            }
            if (packed || dug.Total > 0.0)
                _g.Touched?.Invoke(rect);
            return dug;
        }

        /// <summary>
        /// Where a clump that lands at a place ends up, in columns from there: it rolls down
        /// anything steeper than 45 degrees.
        /// </summary>
        public (int X, int Z) Roll(float cx, float cz, int steps)
        {
            int x0 = Nearest(cx), z0 = Nearest(cz), x = x0, z = z0;
            for (int k = 0; k < steps; k++)
            {
                int best = -1;
                double steepest = 1.0, h = _g.Height[z * _g.Side + x];
                for (int way = 0; way < Ox.Length; way++)
                {
                    int nx = x + Ox[way], nz = z + Oz[way];
                    if (nx < 0 || nz < 0 || nx > _g.Cells || nz > _g.Cells)
                        continue;
                    double steep = (h - _g.Height[nz * _g.Side + nx]) / (_g.CellSize * (way < 4 ? 1.0 : Math.Sqrt(2.0)));
                    if (steep > steepest)
                    {
                        steepest = steep;
                        best = way;
                    }
                }
                if (best < 0)
                    break;
                x += Ox[best];
                z += Oz[best];
            }
            return (x - x0, z - z0);
        }

        /// <summary>The row or column nearest to c that is on the site.</summary>
        public int Nearest(float c) =>
            Math.Clamp((int)Math.Round((double)c, MidpointRounding.AwayFromZero), 0, _g.Cells);

        private static double Distance(int x, int z, float cx, float cz)
        {
            float dx = x - cx, dz = z - cz;
            return MathF.Sqrt(dx * dx + dz * dz);
        }

        private GridRect CircleRect(float cx, float cz, double r)
        {
            int reach = (int)Math.Ceiling(r);
            return new GridRect((int)MathF.Floor(cx) - reach, (int)MathF.Floor(cz) - reach, 2 * reach + 2, 2 * reach + 2)
                .Intersect(_g.Whole);
        }

        /// <summary>Smooth bump: 1 at the centre, 0 at the radius.</summary>
        private static double Falloff(double distance, double radius)
        {
            if (distance >= radius)
                return 0.0;
            double t = distance / radius;
            return (1.0 - t * t) * (1.0 - t * t);
        }
    }
}
