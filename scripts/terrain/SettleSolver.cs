using System.Runtime.InteropServices;
using Godot;
using DiggerGame;

/// <summary>
/// Native-speed settling for DigTerrain (dig_terrain.gd). It gets a window
/// cut out of the terrain's arrays around the region that is still settling,
/// runs several relaxation passes on it (SettleCore.cs) and hands it back.
/// It also builds the ground's chunk meshes (ChunkCore.cs), for the same reason.
/// Only used on a .NET build of Godot; the standard build runs the GDScript
/// version of the same algorithm.
/// </summary>
public partial class SettleSolver : RefCounted
{
    private readonly SettleParams _p = new SettleParams();
    private readonly ChunkLook _look = new ChunkLook();

    public void Configure(float[] tanLoose, float[] tanSolid, float compactedStrength, float floorHeight,
        float epsilon, float cellSize, float topsoilDepth, float gravelDepth, float sandTop, float sandBottom,
        int cells, float[] swell, float[] slide, int slideRestFrames)
    {
        for (int m = 0; m < 4; m++)
        {
            _p.TanLoose[m] = tanLoose[m];
            _p.TanSolid[m] = tanSolid[m];
            _p.Swell[m] = swell[m];
        }
        _p.CompactedStrength = compactedStrength;
        _p.FloorHeight = floorHeight;
        _p.Epsilon = epsilon;
        _p.CellSize = cellSize;
        _p.TopsoilDepth = topsoilDepth;
        _p.GravelDepth = gravelDepth;
        _p.SandTop = sandTop;
        _p.SandBottom = sandBottom;
        _p.Cells = cells;
        _p.SlideAccel = slide[0];
        _p.SlideStart = slide[1];
        _p.SlideMax = slide[2];
        _p.SlideLayer = slide[3];
        _p.SlideRestFrames = slideRestFrames;
        _p.Finish();
    }

    /// <summary>
    /// The starting landscape: the same noise as DigTerrain.natural_height()
    /// and its sand pockets, for every column. Returns [height, sandMask].
    /// </summary>
    public Godot.Collections.Array Generate(int cells, float cellSize, int seed, float reliefHeight)
    {
        var noise = new FastNoiseLite { Seed = seed, Frequency = 0.04f, FractalOctaves = 4 };
        var relief = new FastNoiseLite { Seed = seed + 3, Frequency = 0.008f, FractalOctaves = 2 };
        var sandNoise = new FastNoiseLite { Seed = seed + 7, Frequency = 0.06f };
        int n = cells + 1;
        var height = new float[n * n];
        var sand = new byte[n * n];
        for (int z = 0; z < n; z++)
        {
            float wz = (z - cells * 0.5f) * cellSize;
            for (int x = 0; x < n; x++)
            {
                float wx = (x - cells * 0.5f) * cellSize;
                int i = z * n + x;
                height[i] = noise.GetNoise2D(wx, wz) * 1.2f + relief.GetNoise2D(wx, wz) * reliefHeight;
                sand[i] = (byte)(sandNoise.GetNoise2D(wx, wz) > 0.15f ? 1 : 0);
            }
        }
        return new Godot.Collections.Array { height, sand };
    }

    /// <summary>
    /// Runs up to maxPasses passes over active using arrays that cover window.
    /// Returns [active, dirty, passes, cells changed] and then, for each of height, loose,
    /// looseMat, compaction, tanCell, grass, layers and layerMat, the numbers that are
    /// different now as two arrays: where they go in the whole terrain's array,
    /// and what they are. Writing them back is GDScript's job, one by one, and
    /// that costs more than the settling itself, so it only gets what it needs. dt is the time each pass covers and clock
    /// counts frames (see DigTerrain._settle_step).
    /// </summary>
    public Godot.Collections.Array Run(Rect2I window, Rect2I active, int maxPasses, double dt, int clock,
        float[] height, float[] loose, float[] looseMat, float[] compaction, float[] tanCell, byte[] grass,
        float[] orig, byte[] sandMask, byte[] layers, float[] layerMat)
    {
        if (layerMat.Length == 0)  // no layers in this window yet
            layerMat = new float[layers.Length * SettleCore.Layers * 4];
        var win = new SettleWindow
        {
            Rect = new GridRect(window.Position.X, window.Position.Y, window.Size.X, window.Size.Y),
            Height = height, Loose = loose, LooseMat = looseMat, Compaction = compaction,
            TanCell = tanCell, Grass = grass, Orig = orig, SandMask = sandMask,
            LayerCount = layers, LayerMat = layerMat,
        };
        var act = new GridRect(active.Position.X, active.Position.Y, active.Size.X, active.Size.Y);
        var before = SettleCore.Snapshot(win);
        int passes = SettleCore.Run(_p, win, ref act, out GridRect dirty, maxPasses, dt, clock);
        int[] changed = SettleCore.Changed(win, dirty, before);
        var at = new int[changed.Length];
        for (int k = 0; k < at.Length; k++)
            at[k] = (window.Position.Y + changed[k] / window.Size.X) * (_p.Cells + 1) + window.Position.X
                + changed[k] % window.Size.X;
        var result = new Godot.Collections.Array
        {
            new Rect2I(act.X, act.Z, act.W, act.H),
            new Rect2I(dirty.X, dirty.Z, dirty.W, dirty.H),
            passes,
            changed.Length,
        };
        AddChanges(result, changed, at, height, before.Height, 1);
        AddChanges(result, changed, at, loose, before.Loose, 1);
        AddChanges(result, changed, at, looseMat, before.LooseMat, 4);
        AddChanges(result, changed, at, compaction, before.Compaction, 1);
        AddChanges(result, changed, at, tanCell, before.TanCell, 1);
        AddChanges(result, changed, at, grass, before.Grass, 1);
        AddChanges(result, changed, at, layers, before.LayerCount, 1);
        AddChanges(result, changed, at, layerMat, before.LayerMat, SettleCore.Layers * 4, layers, before.LayerCount);
        return result;
    }

    /// <summary>
    /// Adds the numbers in now that differ from before to result, for arrays with
    /// per numbers a cell: where they go, and what they are. Only the layers a cell has count
    /// (layers, and layersBefore), and those it didn't have before are always sent.
    /// </summary>
    private static void AddChanges<[MustBeVariant] T>(Godot.Collections.Array result, int[] cells, int[] at, T[] now,
        T[] before, int per, byte[] layers = null, byte[] layersBefore = null) where T : struct, System.IEquatable<T>
    {
        var where = new System.Collections.Generic.List<int>(cells.Length);
        var what = new System.Collections.Generic.List<T>(cells.Length);
        for (int k = 0; k < cells.Length; k++)
        {
            int from = cells[k] * per, to = at[k] * per;
            int count = layers == null ? per : layers[cells[k]] * 4;
            int known = layers == null ? per : layersBefore[cells[k]] * 4;
            for (int q = 0; q < count; q++)
            {
                if (q < known && now[from + q].Equals(before[from + q]))
                    continue;
                where.Add(to + q);
                what.Add(now[from + q]);
            }
        }
        result.Add(where.ToArray());
        result.Add(Variant.From(what.ToArray()));
    }

    /// <summary>What the soils look like: see Soil.COLOR_LOOSE and the tables with it.</summary>
    public void ConfigureLook(Color[] loose, Color[] solid, float[] lumps, float coverDepth)
    {
        for (int m = 0; m < 4; m++)
        {
            for (int c = 0; c < 3; c++)
            {
                _look.Loose[m * 3 + c] = loose[m][c];
                _look.Solid[m * 3 + c] = solid[m][c];
            }
            _look.Lumps[m] = lumps[m];
        }
        _look.CoverDepth = coverDepth;
    }

    /// <summary>
    /// DigTerrain._chunk_surface() for the chunk whose first column is first,
    /// from the rows of ground it cut out (see ChunkRows). Returns [vertices, normals, colours, uvs,
    /// spoil], and with textured also the colours and uvs of the grid as the
    /// bytes of an RGBA8 and an RG8 picture.
    /// </summary>
    public Godot.Collections.Array Chunk(Vector2I first, int side, int step, int x0, int width, bool textured,
        float[] height, float[] loose, float[] looseMat, float[] compaction, byte[] grass, float[] orig,
        byte[] sandMask, byte[] layers, float[] layerMat)
    {
        var rows = new ChunkRows
        {
            X0 = x0, W = width, Height = height, Loose = loose, LooseMat = looseMat, Compaction = compaction,
            Grass = grass, Orig = orig, SandMask = sandMask, LayerCount = layers, LayerMat = layerMat,
        };
        var s = ChunkCore.Build(_p, _look, rows, first.X, first.Y, side, step);
        var made = new Godot.Collections.Array
        {
            MemoryMarshal.Cast<float, Vector3>(s.Verts).ToArray(),
            MemoryMarshal.Cast<float, Vector3>(s.Normals).ToArray(),
            MemoryMarshal.Cast<float, Color>(s.Colors).ToArray(),
            MemoryMarshal.Cast<float, Vector2>(s.Texture).ToArray(),
            s.Spoil,
        };
        if (textured)
        {
            made.Add(ChunkCore.Bytes(s.Colors, side * side * 4));
            made.Add(ChunkCore.Bytes(s.Texture, side * side * 2));
        }
        return made;
    }
}
