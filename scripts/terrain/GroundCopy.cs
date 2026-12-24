// The ground as it was at one moment, to go back to or to save. No Godot types, like SoilGrid.cs.

using System;

namespace DiggerGame
{
    public class GroundCopy
    {
        /// <summary>Columns along each side.</summary>
        public readonly int Side;
        /// <summary>The part of the site that had been worked.</summary>
        public GridRect Worked;
        public readonly float[] Height, Loose, Compaction, Orig, TanCell;
        public readonly byte[] LayerCount, Grass, SandMask;
        /// <summary>
        /// By row, and null where there never was any: most of the site has no loose soil, and these
        /// are big.
        /// </summary>
        public readonly float[][] LooseMat, LayerMat;

        public GroundCopy(SoilGrid g)
        {
            Side = g.Side;
            int n = Side * Side;
            Height = new float[n];
            Loose = new float[n];
            Compaction = new float[n];
            Orig = new float[n];
            TanCell = new float[n];
            LayerCount = new byte[n];
            Grass = new byte[n];
            SandMask = new byte[n];
            LooseMat = new float[Side][];
            LayerMat = new float[Side][];
            Take(g, g.Whole);
            TakeSlopes(g);
        }

        /// <summary>
        /// Copies the slope limits of the whole site as they are now. They change with the weather as
        /// well, everywhere.
        /// </summary>
        public void TakeSlopes(SoilGrid g) => Array.Copy(g.TanCell, TanCell, TanCell.Length);

        public void PutBackSlopes(SoilGrid g) => Array.Copy(TanCell, g.TanCell, TanCell.Length);

        /// <summary>Copies the columns in rect as they are now, but for the slope limits.</summary>
        public void Take(SoilGrid g, GridRect rect)
        {
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                int at = z * Side + rect.X, w = rect.W;
                Array.Copy(g.Height, at, Height, at, w);
                Array.Copy(g.Loose, at, Loose, at, w);
                Array.Copy(g.Compaction, at, Compaction, at, w);
                Array.Copy(g.Orig, at, Orig, at, w);
                Array.Copy(g.LayerCount, at, LayerCount, at, w);
                Array.Copy(g.Grass, at, Grass, at, w);
                Array.Copy(g.SandMask, at, SandMask, at, w);
                TakeRow(ref LooseMat[z], g.LooseMat, rect.X, at, w, 4, Loose.AsSpan(at, w).ContainsAnyExcept(0f));
                TakeRow(ref LayerMat[z], g.LayerMat, rect.X, at, w, SoilGrid.Layers * 4,
                    LayerCount.AsSpan(at, w).ContainsAnyExcept((byte)0));
            }
        }

        private void TakeRow(ref float[] row, float[] from, int x, int at, int count, int per, bool any)
        {
            if (row == null && !any)
                return;
            row ??= new float[Side * per];
            Array.Copy(from, at * per, row, x * per, count * per);
        }

        /// <summary>Puts the columns in rect back in g, but for the slope limits.</summary>
        public void PutBack(SoilGrid g, GridRect rect)
        {
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                int at = z * Side + rect.X, w = rect.W;
                Array.Copy(Height, at, g.Height, at, w);
                Array.Copy(Loose, at, g.Loose, at, w);
                Array.Copy(Compaction, at, g.Compaction, at, w);
                Array.Copy(Orig, at, g.Orig, at, w);
                Array.Copy(LayerCount, at, g.LayerCount, at, w);
                Array.Copy(Grass, at, g.Grass, at, w);
                Array.Copy(SandMask, at, g.SandMask, at, w);
                if (LooseMat[z] == null)
                    Array.Clear(g.LooseMat, at * 4, w * 4);
                else
                    Array.Copy(LooseMat[z], rect.X * 4, g.LooseMat, at * 4, w * 4);
                const int per = SoilGrid.Layers * 4;
                if (LayerMat[z] != null)
                    Array.Copy(LayerMat[z], rect.X * per, g.LayerMat, at * per, w * per);
            }
        }

        /// <summary>Whether g isn't the same as this in the columns in rect.</summary>
        public bool Differs(SoilGrid g, GridRect rect)
        {
            for (int z = rect.Z; z < rect.EndZ; z++)
            {
                int at = z * Side + rect.X, w = rect.W;
                if (Differ(Height, g.Height, at, w) || Differ(Loose, g.Loose, at, w)
                    || Differ(Compaction, g.Compaction, at, w) || Differ(Orig, g.Orig, at, w)
                    || Differ(LayerCount, g.LayerCount, at, w) || Differ(Grass, g.Grass, at, w)
                    || Differ(SandMask, g.SandMask, at, w)
                    || Differ(LooseMat[z], rect.X, g.LooseMat, at, w, 4)
                    || Differ(LayerMat[z], rect.X, g.LayerMat, at, w, SoilGrid.Layers * 4))
                    return true;
            }
            return false;
        }

        private static bool Differ<T>(T[] a, T[] b, int at, int count) =>
            !a.AsSpan(at, count).SequenceEqual(b.AsSpan(at, count));

        // Without a row there is nothing loose there, which the arrays above have shown.
        private static bool Differ(float[] row, int x, float[] now, int at, int count, int per) =>
            row != null && !row.AsSpan(x * per, count * per).SequenceEqual(now.AsSpan(at * per, count * per));
    }
}
