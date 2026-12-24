// Which ground is still to settle, and how much of it to do each frame. No Godot types, like
// SoilGrid.cs.

using System;
using System.Collections.Generic;
using System.Diagnostics;

namespace DiggerGame
{
    public class SettleQueue
    {
        private const int MostRegions = 12;

        private readonly SoilGrid _g;
        /// <summary>Told which columns slid.</summary>
        private readonly Action<GridRect> _slid;

        /// <summary>The region being settled now (empty = at rest).</summary>
        public GridRect Active { get; private set; }
        /// <summary>
        /// Other regions still settling. Far-apart work (a pit here, a spoil heap over there, rain
        /// loosening slopes all over the site) stays apart instead of in one region spanning
        /// everything between.
        /// </summary>
        private readonly List<GridRect> _others = new List<GridRect>();

        private int _clock;            // frames, to tell what is still sliding
        private double _cellUs = 0.1;  // smoothed time one pass takes per column
        private int _rest;             // frames to go without settling
        private double _owed;          // time since the last settling (s)
        private int _turns = 1;        // regions that got a turn then

        // Slopes to check again after the ground's wetness changed.
        private GridRect _sweep;
        private int _sweepRow;
        private GridRect _again;       // and once that is done, these

        public SettleQueue(SoilGrid grid, Action<GridRect> slid)
        {
            _g = grid;
            _slid = slid;
        }

        public bool Settling => Active.HasArea || _others.Count > 0;

        public int Regions => _others.Count + (Active.HasArea ? 1 : 0);

        /// <summary>Total columns in all regions still settling.</summary>
        public int Columns
        {
            get
            {
                int n = Active.Area;
                foreach (var r in _others)
                    n += r.Area;
                return n;
            }
        }

        /// <summary>Takes everything to be at rest.</summary>
        public void Clear()
        {
            Active = new GridRect();
            _others.Clear();
            _sweep = new GridRect();
            _again = new GridRect();
        }

        /// <summary>
        /// Adds rect to the work: merged into a nearby region when that doesn't waste much,
        /// otherwise as a region of its own.
        /// </summary>
        public void Add(GridRect rect)
        {
            rect = rect.Intersect(_g.Whole);
            if (!rect.HasArea)
                return;
            if (!Active.HasArea)
            {
                Active = rect;
                return;
            }
            if (WorthMerging(Active, rect))
            {
                Active = Active.Merge(rect);
                return;
            }
            for (int k = 0; k < _others.Count; k++)
            {
                if (WorthMerging(_others[k], rect))
                {
                    _others[k] = _others[k].Merge(rect);
                    return;
                }
            }
            if (_others.Count >= MostRegions)
                _others[0] = _others[0].Merge(rect);  // too many: fold it into the oldest one
            else
                _others.Add(rect);
        }

        private static bool WorthMerging(GridRect a, GridRect b) =>
            a.Merge(b).Area <= (a.Area + b.Area) * 1.3 + 1024;

        /// <summary>Moves on to the next region, dropping this one if it has come to rest.</summary>
        private void Next()
        {
            if (_others.Count == 0)
                return;
            if (Active.HasArea)
                _others.Add(Active);
            Active = _others[0];
            _others.RemoveAt(0);
        }

        /// <summary>Settles the active region: see SettleCore.Run.</summary>
        private int Settle(int maxPasses, double dt)
        {
            var active = Active;
            int passes = SettleCore.Run(_g, ref active, out var dirty, maxPasses, dt, _clock);
            Active = active;
            if (dirty.HasArea)
                _slid(dirty);
            return passes;
        }

        /// <summary>Starts a physics frame, and returns whether there is anything to settle.</summary>
        public bool Begin()
        {
            _clock++;
            if (!Active.HasArea)
                Next();
            return Active.HasArea;
        }

        /// <summary>
        /// This frame's settling, after Begin. As many passes as fit in the budget, up to
        /// mostPasses, each covering a longer stretch of time when there are fewer. If even one
        /// takes longer than the budget, the next frames go without and the pass after them covers
        /// their time too. So big slides don't drag the frame rate down, and they don't turn into
        /// slow motion either. Returns the passes done.
        /// </summary>
        public int Frame(double delta, double budgetMs, int mostPasses)
        {
            _owed += delta;
            if (_rest > 0)
            {
                _rest--;
                return 0;
            }
            var watch = Stopwatch.StartNew();
            double fit = budgetMs * 1000.0 / Math.Max(Columns * _cellUs, 1.0);
            int want = (int)Math.Clamp(fit, 1.0, mostPasses);
            int turns = _others.Count + 1;
            // When there wasn't time for every region, they take turns.
            double span = Math.Min(_owed * Math.Max((double)turns / _turns, 1.0), delta * 4.0);
            _owed = 0.0;
            _turns = 0;
            int passes = 0;
            while (_turns < turns)
            {
                int area = Active.Area;
                double from = watch.Elapsed.TotalMilliseconds;
                int did = Settle(want, span / want);
                if (did > 0)
                    _cellUs += ((watch.Elapsed.TotalMilliseconds - from) * 1000.0 / ((double)area * did) - _cellUs) * 0.1;
                passes += did;
                _turns++;
                Next();
                if (watch.Elapsed.TotalMilliseconds > budgetMs)
                    break;
            }
            _rest = (int)Math.Min(watch.Elapsed.TotalMilliseconds / Math.Max(budgetMs, 0.001), 3.0);
            return passes;
        }

        /// <summary>
        /// Settles everything until it is at rest, or for maxPasses. Slides don't take time.
        /// </summary>
        public int Finish(int maxPasses)
        {
            Sweep(-1.0);
            int passes = 0;
            if (!Active.HasArea)
                Next();
            while (Active.HasArea && passes < maxPasses)
            {
                passes += Math.Max(Settle(Math.Min(64, maxPasses - passes), 0.0), 1);
                Next();
            }
            return passes;
        }

        /// <summary>
        /// Checks the slopes in rect again, a few rows at a time in Sweep, because the slopes that
        /// soil stands at have changed. Only the columns that are too steep now are settled.
        /// </summary>
        public void Recheck(GridRect rect)
        {
            if (_sweep.HasArea)
            {
                _again = rect;  // finish this sweep, then go round once more
                return;
            }
            _sweep = rect;
            _sweepRow = rect.Z;
        }

        /// <summary>
        /// Works through Recheck for up to budgetMs (all of it if that is negative): refreshes the
        /// slope limit of each loose column in a row, then checks the row above, now that both of
        /// its rows are up to date.
        /// </summary>
        public void Sweep(double budgetMs)
        {
            if (!_sweep.HasArea)
                return;
            var watch = Stopwatch.StartNew();
            var r = _sweep;
            while (_sweepRow <= r.EndZ)
            {
                int z = _sweepRow;
                if (z < r.EndZ)
                {
                    for (int i = z * _g.Side + r.X; i < z * _g.Side + r.EndX; i++)
                    {
                        if (_g.Loose[i] > 0f)
                            _g.UpdateTan(i);
                    }
                }
                if (z > r.Z)
                    AddUnstable(z - 1, r.X, r.EndX);
                _sweepRow++;
                if (budgetMs >= 0.0 && watch.Elapsed.TotalMilliseconds > budgetMs)
                    break;
            }
            if (_sweepRow <= r.EndZ)
                return;
            _sweep = _again;
            _sweepRow = _sweep.Z;
            _again = new GridRect();
        }

        /// <summary>
        /// Adds the columns in row z, from x0 up to x1, that are steeper than they can stand at
        /// against any neighbour after them. Runs closer than 16 columns are added together. The
        /// same tests as in SettleCore.Run.
        /// </summary>
        private void AddUnstable(int z, int x0, int x1)
        {
            int from = -1, to = -1;
            for (int x = x0; x < x1; x++)
            {
                for (int k = 0; k < 4; k++)
                {
                    int bx = x + SettleCore.Ox[k], bz = z + SettleCore.Oz[k];
                    if (bx < 0 || bx > _g.Cells || bz > _g.Cells)
                        continue;
                    double dist = _g.CellSize * (k >= 2 ? Math.Sqrt(2.0) : 1.0);
                    if (!Unstable(z * _g.Side + x, bz * _g.Side + bx, dist))
                        continue;
                    if (from >= 0 && Math.Min(x, bx) > to + 16)
                    {
                        Add(new GridRect(from, z, to - from + 1, 2).Grow(1));
                        from = -1;
                    }
                    from = from < 0 ? Math.Min(x, bx) : Math.Min(from, Math.Min(x, bx));
                    to = Math.Max(to, Math.Max(x, bx));
                }
            }
            if (from >= 0)
                Add(new GridRect(from, z, to - from + 1, 2).Grow(1));
        }

        private bool Unstable(int a, int b, double dist)
        {
            var p = _g.Rules;
            int hi = _g.Height[a] > _g.Height[b] ? a : b, lo = hi == a ? b : a;
            double drop = (double)_g.Height[hi] - _g.Height[lo];
            if (drop <= p.TanMin * dist + p.Epsilon)
                return false;
            if (_g.Loose[hi] > 0f && drop > _g.TanCell[hi] * dist + p.Epsilon)
                return true;
            double top = (double)_g.Height[hi] - _g.Loose[hi], face = top - _g.Height[lo];
            return face > p.TanSolidMin * dist + p.Epsilon
                && face > p.TanSolid[_g.MaterialAt(hi, top - 0.01)] * dist + p.Epsilon;
        }
    }
}
