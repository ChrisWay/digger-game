// How the ground settles: slopes that are too steep slide until they aren't. No Godot
// types, like SoilGrid.cs.

using System.Runtime.Intrinsics;

namespace DiggerGame
{
    public static class SettleCore
    {
        /// <summary>The neighbours after a column: each pair is looked at once.</summary>
        internal static readonly int[] Ox = { 1, 0, 1, -1 };
        internal static readonly int[] Oz = { 0, 1, 1, 1 };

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
        /// Runs up to maxPasses passes over active and stops early once at rest.
        /// Returns the passes done; active is updated and dirty covers every
        /// column that was written to. dt is the time each pass covers (0:
        /// slides are instant) and clock counts frames.
        /// </summary>
        public static int Run(SoilGrid g, ref GridRect active, out GridRect dirty, int maxPasses, double dt = 0.0,
            int clock = 0)
        {
            var p = g.Rules;
            var swell = p.Swell;
            var slideSpeed = g.SlideSpeed;
            var slideStamp = g.SlideStamp;
            double flux = p.SlideLayer / g.CellSize * dt;
            double gather = p.SlideAccel * dt * maxPasses;
            int cells = g.Cells, w = g.Side;
            var height = g.Height;
            var loose = g.Loose;
            var compaction = g.Compaction;
            var tanCell = g.TanCell;
            var grass = g.Grass;
            var layerCount = g.LayerCount;
            var swellMix = p.SwellMix;
            // Columns whose slope limit is out of date. Most change several times
            // before anything asks for it, and working it out is a big part of the job.
            var stale = g.Stale;
            double dAxis = g.CellSize, dDiag = g.CellSize * System.Math.Sqrt(2.0);
            // Below this slope nothing can move: no angle of repose is gentler.
            double quietAxis = p.TanMin * dAxis, quietDiag = p.TanMin * dDiag;
            dirty = new GridRect();
            int passes = 0;
            while (passes < maxPasses && active.HasArea)
            {
                passes++;
                int minx = cells + 1, minz = cells + 1, maxx = -1, maxz = -1;
                // Every column written to, even by moves too small to keep the
                // region active.
                int tminx = cells + 1, tminz = cells + 1, tmaxx = -1, tmaxz = -1;
                for (int z = active.Z; z < active.EndZ; z++)
                {
                    for (int x = active.X; x < active.EndX; x++)
                    {
                        int a = z * w + x;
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
                            int b = bz * w + bx;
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
                            if (dt > 0.0)
                            {
                                int stamp = slideStamp[hi];
                                speed = clock - stamp <= p.SlideRestFrames ? slideSpeed[hi] : p.SlideStart;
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
                                int mat = g.MaterialAt(hi, solidTop - 0.01);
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
                                            double room = g.SpareRoom(hi);
                                            compaction[hi] = (float)(compaction[hi] * (room / (room + c * gain)));
                                        }
                                        g.PutBelow(hi, mat, c);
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
                                g.UpdateTan(hi);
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
                                    var sliding = g.TakeTop(hi, m);
                                    // Whatever packing it had is lost on the way down.
                                    double spare = Vector256.Sum(sliding * swellMix);
                                    double gain = Vector256.Sum(sliding) + spare;
                                    double room = g.SpareRoom(lo);
                                    g.PutOnTop(lo, sliding);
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
                                    if (dt > 0.0 && (clock - slideStamp[lo] > p.SlideRestFrames
                                        || slideSpeed[lo] < speed))
                                    {
                                        slideSpeed[lo] = (float)speed;
                                        slideStamp[lo] = clock;
                                    }
                                }
                            }
                            if (moved > 0.0 && dt > 0.0)
                            {
                                slideSpeed[hi] = (float)speed;
                                slideStamp[hi] = clock;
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
                active = changed.Grow(1).Intersect(g.Whole);
            }
            for (int z = dirty.Z; z < dirty.EndZ; z++)
            {
                for (int i = z * w + dirty.X; i < z * w + dirty.EndX; i++)
                {
                    if (stale[i])
                        g.UpdateTan(i);
                    stale[i] = false;
                }
            }
            return passes;
        }
    }
}
