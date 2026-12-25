using System;
using Godot.Collections;

namespace DiggerGame
{
    /// <summary>
    /// The ground as it is kept in a saved site (see Sites in sites.gd): a dictionary with the
    /// arrays of SoilGrid. Files from older versions of the game have the same ones.
    /// </summary>
    public static class GroundFile
    {
        /// <summary>Names of the arrays that are kept whole, in the order of Arrays.</summary>
        public static readonly string[] Names =
            { "height", "loose", "loose_mat", "compaction", "tan", "orig", "layers", "grass", "sand_mask" };

        public static System.Array[] Arrays(SoilGrid g) => new System.Array[]
            { g.Height, g.Loose, g.LooseMat, g.Compaction, g.TanCell, g.Orig, g.LayerCount, g.Grass, g.SandMask };

        private const int RowSize = SoilGrid.Layers * 4;

        public static void Save(GroundCopy g, double cellSize, Dictionary state)
        {
            state["cells"] = g.Side - 1;
            state["cell_size"] = cellSize;
            state["disturbed"] = new Godot.Rect2I(g.Worked.X, g.Worked.Z, g.Worked.W, g.Worked.H);
            var looseMat = new float[g.Side * g.Side * 4];
            for (int z = 0; z < g.Side; z++)
                g.LooseMat[z]?.CopyTo(looseMat, z * g.Side * 4);
            var arrays = new System.Array[]
                { g.Height, g.Loose, looseMat, g.Compaction, g.TanCell, g.Orig, g.LayerCount, g.Grass, g.SandMask };
            for (int k = 0; k < arrays.Length; k++)
                Put(state, Names[k], arrays[k]);
            // This is the biggest by far: only the rows that have layers in them are kept, one after
            // the other.
            var rows = new float[LayeredRows(g.Side, g.LayerCount) * g.Side * RowSize];
            int at = 0;
            for (int z = 0; z < g.Side; z++)
            {
                if (!HasLayers(g.Side, g.LayerCount, z))
                    continue;
                g.LayerMat[z].CopyTo(rows, at);
                at += g.Side * RowSize;
            }
            Put(state, "layer_mat", rows);
        }

        private static void Put(Dictionary state, string name, System.Array numbers)
        {
            using Godot.Variant value = numbers is float[] f ? f : (byte[])numbers;
            state[name] = value;
        }

        private static bool HasLayers(int side, byte[] counts, int z) =>
            counts.AsSpan(z * side, side).ContainsAnyExcept((byte)0);

        private static int LayeredRows(int side, byte[] counts)
        {
            int rows = 0;
            for (int z = 0; z < side; z++)
                rows += HasLayers(side, counts, z) ? 1 : 0;
            return rows;
        }

        /// <summary>
        /// Whether state is from Save, for ground of this size. The cells may be twice as wide, as
        /// they were before fine_cells was the normal thing.
        /// </summary>
        public static bool Fits(SoilGrid g, Dictionary state) =>
            Fits(g.Cells, g.CellSize, state) || Fits(g.Cells / 2, g.CellSize * 2.0, state);

        private static bool Fits(int cells, double cellSize, Dictionary state)
        {
            if (!Has(state, "cells", Godot.Variant.Type.Int) || state["cells"].AsInt32() != cells
                || !Has(state, "cell_size", Godot.Variant.Type.Float)
                || !Godot.Mathf.IsEqualApprox(state["cell_size"].AsDouble(), cellSize)
                || !Has(state, "disturbed", Godot.Variant.Type.Rect2I) || !Has(state, "moisture", Godot.Variant.Type.Float))
                return false;
            int side = cells + 1;
            // Before there were layers it was all mixed.
            bool layered = state.ContainsKey("layers") || state.ContainsKey("layer_mat");
            foreach (string name in Names)
            {
                if (name == "layers" && !layered)
                    continue;
                bool floats = name is not ("layers" or "grass" or "sand_mask");
                if (!Has(state, name, floats ? Godot.Variant.Type.PackedFloat32Array : Godot.Variant.Type.PackedByteArray))
                    return false;
                int size = floats ? state[name].AsFloat32Array().Length : state[name].AsByteArray().Length;
                if (size != side * side * (name == "loose_mat" ? 4 : 1))
                    return false;
            }
            return !layered || Has(state, "layer_mat", Godot.Variant.Type.PackedFloat32Array)
                && state["layer_mat"].AsFloat32Array().Length == LayeredRows(side, state["layers"].AsByteArray()) * side * RowSize;
        }

        private static bool Has(Dictionary state, string name, Godot.Variant.Type type) =>
            state.TryGetValue(name, out var value) && value.VariantType == type;

        /// <summary>
        /// Puts back what Save gave, which has to fit, and returns the part of the site that had been
        /// worked.
        /// </summary>
        public static GridRect Load(SoilGrid g, Dictionary state)
        {
            var r = state["disturbed"].AsRect2I();
            var worked = new GridRect(r.Position.X, r.Position.Y, r.Size.X, r.Size.Y);
            if (state["cells"].AsInt32() == g.Cells)
            {
                Fill(g, state);
                return worked;
            }
            var wide = new SoilGrid(g.Rules, g.Cells / 2, g.CellSize * 2.0);
            Fill(wide, state);
            g.TakeOver(wide);
            // The columns next to it are partly made of it.
            return worked.HasArea
                ? new GridRect(worked.X * 2 - 1, worked.Z * 2 - 1, worked.W * 2 + 1, worked.H * 2 + 1).Intersect(g.Whole)
                : worked;
        }

        private static void Fill(SoilGrid g, Dictionary state)
        {
            var arrays = Arrays(g);
            for (int k = 0; k < arrays.Length; k++)
            {
                if (!state.ContainsKey(Names[k]))
                    System.Array.Clear(arrays[k]);
                else if (arrays[k] is float[] f)
                    state[Names[k]].AsFloat32Array().CopyTo(f, 0);
                else
                    state[Names[k]].AsByteArray().CopyTo(arrays[k], 0);
            }
            if (!state.ContainsKey("layers"))
                return;
            var rows = state["layer_mat"].AsFloat32Array();
            int w = g.Side * RowSize, at = 0;
            for (int z = 0; z < g.Side; z++)
            {
                if (!HasLayers(g.Side, g.LayerCount, z))
                    continue;
                System.Array.Copy(rows, at, g.LayerMat, z * w, w);
                at += w;
            }
        }
    }
}
