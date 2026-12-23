using Godot;
using DiggerGame;

/// <summary>
/// Native-speed settling for DigTerrain (dig_terrain.gd). It gets a window
/// cut out of the terrain's arrays around the region that is still settling,
/// runs several relaxation passes on it (SettleCore.cs) and hands it back.
/// Only used on a .NET build of Godot; the standard build runs the GDScript
/// version of the same algorithm.
/// </summary>
public partial class SettleSolver : RefCounted
{
    private readonly SettleParams _p = new SettleParams();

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
    /// Returns [height, loose, looseMat, compaction, tanCell, grass, active, dirty, passes, changed,
    /// layers, layerMat], where changed lists the window indices of the cells whose height or
    /// loose depth moved, so the caller only has to copy those back (copying
    /// every cell of a big dirty rectangle back in GDScript costs far more
    /// than the settling itself). dt is the time each pass covers and clock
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
        return new Godot.Collections.Array
        {
            height, loose, looseMat, compaction, tanCell, grass,
            new Rect2I(act.X, act.Z, act.W, act.H),
            new Rect2I(dirty.X, dirty.Z, dirty.W, dirty.H),
            passes,
            changed,
            layers, layerMat,
        };
    }
}
