using System;
using System.Runtime.InteropServices;
using System.Runtime.Intrinsics;
using Godot;
using DiggerGame;

/// <summary>
/// The ground, for DigTerrain (dig_terrain.gd), which is what the rest of the game talks to and
/// explains what each of these is for. It keeps every column of the site (SoilGrid.cs) and does all
/// the work on them: digging and tipping (Digging.cs), settling (SettleQueue.cs, SettleCore.cs) and
/// building the chunks' meshes (ChunkCore.cs). GDScript is too slow for that, and handing it the
/// arrays would copy them.
/// </summary>
public partial class Ground : RefCounted
{
    /// <summary>The ground in rect (in columns) has moved: dug, tipped on, pressed or slid.</summary>
    [Signal]
    public delegate void ChangedEventHandler(Rect2I rect);

    /// <summary>Loose soil is sliding at pos, by drop metres this frame.</summary>
    [Signal]
    public delegate void SlidEventHandler(Vector3 pos, double drop, int material);

    /// <summary>Where the middle of the site is, in the world.</summary>
    public Vector3 Origin { get; set; }

    private readonly SoilRules _rules = new SoilRules();
    private readonly ChunkLook _look = new ChunkLook();
    private readonly double[] _digStrength = new double[4], _digStrengthWet = new double[4];
    private double _looseDigStrength;
    private SoilGrid _g;
    private Digging _digging;
    private SettleQueue _queue;
    private ChunkQueue _chunks;
    private int _chunkCells;
    private FastNoiseLite _bumps, _relief;
    private double _reliefHeight;
    private GroundCopy _start;     // as it was at Remember
    private long _startTime;       // when, by ChunkQueue
    private GroundCopy _toSave;    // as it was at the last KeepForSaving
    private long _toSaveTime;
    private readonly object _saving = new object();
    private GridRect _worked;  // everything touched since the last reset
    private readonly Random _random = new Random();

    // Setting up.

    public void Setup(int cells, double cellSize, int chunkCells)
    {
        _g = new SoilGrid(_rules, cells, cellSize) { Touched = Touch };
        _digging = new Digging(_g);
        _queue = new SettleQueue(_g, Moved);
        _chunkCells = chunkCells;
        _chunks = new ChunkQueue(cells, chunkCells);
    }

    /// <summary>
    /// How the soils behave: the exports of DigTerrain and the tables in Soil, by the names they
    /// have there. Call it again when any have changed.
    /// </summary>
    public void Configure(Godot.Collections.Dictionary how)
    {
        double One(string name) => how[name].AsDouble();
        void Each(string name, double[] to) => how[name].AsFloat64Array().CopyTo(to, 0);
        Each("tan_loose", _rules.TanLoose);
        Each("tan_solid", _rules.TanSolid);
        Each("swell", _rules.Swell);
        Each("dig_strength", _digStrength);
        Each("dig_strength_wet", _digStrengthWet);
        _looseDigStrength = One("loose_dig_strength");
        _rules.CompactedStrength = One("compacted_strength");
        _rules.CompactReach = One("compact_reach");
        _rules.FloorHeight = One("floor_height");
        _rules.Epsilon = One("settle_epsilon");
        _rules.TopsoilDepth = One("topsoil_depth");
        _rules.GravelDepth = One("gravel_depth");
        _rules.SandTop = One("sand_top");
        _rules.SandBottom = One("sand_bottom");
        _rules.SinkDepth = One("sink_depth");
        _rules.SinkShare = One("sink_share");
        _rules.SlideAccel = One("slide_accel");
        _rules.SlideStart = One("slide_start");
        _rules.SlideMax = One("slide_max");
        _rules.SlideLayer = One("slide_layer");
        _rules.SlideRestFrames = (int)One("slide_rest_frames");
        _rules.Finish();
    }

    /// <summary>What the soils look like: see Soil.COLOR_LOOSE and the tables with it.</summary>
    public void ConfigureLook(Color[] loose, Color[] solid, float[] lumps, double coverDepth)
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
    /// Makes the starting landscape out of noise, all undisturbed: small bumps, gentle relief and
    /// where the pockets of sand are.
    /// </summary>
    public void Generate(FastNoiseLite bumps, FastNoiseLite relief, FastNoiseLite sand, double reliefHeight)
    {
        _bumps = bumps;
        _relief = relief;
        _reliefHeight = reliefHeight;
        for (int z = 0; z < _g.Side; z++)
        {
            float wz = (float)((z - _g.Cells * 0.5) * _g.CellSize);
            for (int x = 0; x < _g.Side; x++)
            {
                float wx = (float)((x - _g.Cells * 0.5) * _g.CellSize);
                int i = z * _g.Side + x;
                _g.Height[i] = (float)NaturalHeight(wx, wz);
                _g.SandMask[i] = (byte)(sand.GetNoise2D(wx, wz) > 0.15f ? 1 : 0);
            }
        }
        _g.Restart();
        _queue.Clear();
        _worked = new GridRect();
        Moved(_g.Whole);
    }

    private double NaturalHeight(float x, float z) =>
        _bumps.GetNoise2D(x, z) * 1.2 + _relief.GetNoise2D(x, z) * _reliefHeight;

    /// <summary>
    /// The landscape past the edge of the site, from its middle: the same ground at the fence, rising
    /// into hills further out.
    /// </summary>
    public double OutsideHeight(double x, double z)
    {
        double half = _g.Cells * _g.CellSize * 0.5;
        double away = Math.Max(Math.Abs(x) - half, Math.Abs(z) - half);
        double hills = Mathf.SmoothStep(20.0, 260.0, away)
            * (_relief.GetNoise2D((float)(x * 0.35 + 500.0), (float)(z * 0.35)) + 0.6) * 30.0;
        return NaturalHeight((float)x, (float)z) + Math.Max(hills, 0.0);
    }

    // Changes.

    private static Rect2I ToRect(GridRect r) => new Rect2I(r.X, r.Z, r.W, r.H);

    private static GridRect ToGrid(Rect2I r) => new GridRect(r.Position.X, r.Position.Y, r.Size.X, r.Size.Y);

    /// <summary>Call this after changing columns in rect: they may have to settle.</summary>
    public void Touch(Rect2I rect) => Touch(ToGrid(rect));

    private void Touch(GridRect rect)
    {
        var r = rect.Grow(1).Intersect(_g.Whole);
        _worked = _worked.HasArea ? _worked.Merge(r) : r;
        _queue.Add(r);
        Moved(r);
    }

    private void Moved(GridRect rect)
    {
        _chunks.Add(rect);
        EmitSignal(SignalName.Changed, ToRect(rect));
    }

    /// <summary>Everything touched since the last reset, in columns.</summary>
    public Rect2I Worked() => ToRect(_worked);

    // What the ground is like at a place in the world.

    /// <summary>A place as columns, x and z.</summary>
    public Vector2 ToColumns(Vector3 at) => new Vector2(
        (float)((at.X - Origin.X) / _g.CellSize + _g.Cells * 0.5),
        (float)((at.Z - Origin.Z) / _g.CellSize + _g.Cells * 0.5));

    private bool OnSite(Vector2 c) => c.X >= 0f && c.Y >= 0f && c.X <= _g.Cells && c.Y <= _g.Cells;

    private int Nearest(Vector2 c) => _digging.Nearest(c.Y) * _g.Side + _digging.Nearest(c.X);

    public double HeightAt(Vector3 at)
    {
        var c = ToColumns(at);
        if (!OnSite(c))
            return OutsideHeight(at.X - Origin.X, at.Z - Origin.Z) + Origin.Y;
        var (i, fx, fz) = Between(c);
        var h = _g.Height;
        return Blend(h[i], h[i + 1], h[i + _g.Side], h[i + _g.Side + 1], fx, fz) + Origin.Y;
    }

    public double FirmHeightAt(Vector3 at)
    {
        var (i, fx, fz) = Between(ToColumns(at));
        return Blend(_g.Firm(i), _g.Firm(i + 1), _g.Firm(i + _g.Side), _g.Firm(i + _g.Side + 1), fx, fz) + Origin.Y;
    }

    /// <summary>The first of the four columns around c, and how far c is towards the others.</summary>
    private (int, double, double) Between(Vector2 c)
    {
        int x = Math.Clamp((int)MathF.Floor(c.X), 0, _g.Cells - 1), z = Math.Clamp((int)MathF.Floor(c.Y), 0, _g.Cells - 1);
        return (z * _g.Side + x, Math.Clamp((double)c.X - x, 0.0, 1.0), Math.Clamp((double)c.Y - z, 0.0, 1.0));
    }

    private static double Blend(double h00, double h10, double h01, double h11, double fx, double fz)
    {
        double near = h00 + (h10 - h00) * fx, far = h01 + (h11 - h01) * fx;
        return near + (far - near) * fz;
    }

    /// <summary>
    /// The column nearest to a place: whether it has its grass (0 or 1), how thick the loose soil on
    /// it is, how compacted that is and what undisturbed material is under it.
    /// </summary>
    public Vector4 CoverAt(Vector3 at) => Cover(Nearest(ToColumns(at)));

    public Vector4 Cover(int column) => new Vector4(_g.Grass[column], _g.Loose[column], _g.Compaction[column],
        _g.NativeUnder(column));

    /// <summary>The material on the surface.</summary>
    public int MaterialAt(Vector3 at)
    {
        int i = Nearest(ToColumns(at));
        if (_g.Loose[i] <= 0.03f)
            return _g.NativeUnder(i);
        var top = _g.LayerMix(i, _g.LayerCount[i]);
        int most = 0;
        for (int m = 1; m < 4; m++)
            most = top[m] > top[most] ? m : most;
        return most;
    }

    /// <summary>How hard the ground is to cut, wet (0..1) as it is.</summary>
    public double DigStrengthAt(Vector3 at, double wet)
    {
        var c = ToColumns(at);
        if (!OnSite(c))
            return _digStrength[SoilGrid.Clay];
        int i = Nearest(c);
        double y = at.Y - Origin.Y;
        if (y > (double)_g.Height[i] - _g.Loose[i])
            return _looseDigStrength + (0.9 - _looseDigStrength) * _g.Compaction[i];
        int m = _g.MaterialAt(i, y);
        return _digStrength[m] + (_digStrengthWet[m] - _digStrength[m]) * wet;
    }

    public Vector3 Roll(Vector3 at, int steps)
    {
        var c = ToColumns(at);
        var (x, z) = _digging.Roll(c.X, c.Y, steps);
        if (x == 0 && z == 0)
            return at;
        int i = (_digging.Nearest(c.Y) + z) * _g.Side + _digging.Nearest(c.X) + x;
        return new Vector3((float)(at.X + x * _g.CellSize), _g.Height[i] + Origin.Y, (float)(at.Z + z * _g.CellSize));
    }

    // Digging and tipping. What came out is six numbers: the volume, how much of that was
    // undisturbed ground, and the volume of each material.

    private static double[] Answer(Dug dug) =>
        new[] { dug.Total, dug.Solid, dug.Soil[0], dug.Soil[1], dug.Soil[2], dug.Soil[3] };

    public double[] Dig(Vector3 at, double radius, double depth, double maxVolume)
    {
        var c = ToColumns(at);
        return Answer(_digging.Dig(c.X, c.Y, radius, depth, maxVolume));
    }

    public double[] Carve(Vector3 at, double radius, double targetY, double maxVolume)
    {
        var c = ToColumns(at);
        return Answer(_digging.Carve(c.X, c.Y, radius, targetY - Origin.Y, maxVolume));
    }

    public void Deposit(Vector3 at, double radius, double volume, double[] mix)
    {
        var c = ToColumns(at);
        _digging.Deposit(c.X, c.Y, radius, volume, Vector256.Create(mix));
    }

    public double Press(Vector3 at, double radius, double targetY, Vector3 side, double compact, double displace,
        double most)
    {
        var c = ToColumns(at);
        return _digging.Press(c.X, c.Y, radius, targetY - Origin.Y, side.X, side.Z, compact, displace, most);
    }

    public double[] StrikeOff(Rect2I rect, int[] columns, float[] downTo, float[] most, float[] pack, double over,
        double limit)
    {
        var target = new double[downTo.Length];
        for (int k = 0; k < target.Length; k++)
            target[k] = (double)downTo[k] - Origin.Y;
        return Answer(_digging.StrikeOff(ToGrid(rect), columns, target, most, pack, over - Origin.Y, limit));
    }

    // Settling.

    /// <summary>
    /// A physics frame's settling: see SettleQueue.Frame. When somebody is listening, a few random
    /// spots on each slide are reported. Returns the passes done.
    /// </summary>
    public int Settle(double delta, double budgetMs, int mostPasses, bool listening)
    {
        if (!_queue.Begin())
            return 0;
        var area = _queue.Active;
        var spots = new int[listening ? Math.Clamp(area.Area / 150, 2, 12) : 0];
        var were = new float[spots.Length];
        for (int k = 0; k < spots.Length; k++)
        {
            spots[k] = (area.Z + _random.Next(area.H)) * _g.Side + area.X + _random.Next(area.W);
            were[k] = _g.Height[spots[k]];
        }
        int passes = _queue.Frame(delta, budgetMs, mostPasses);
        for (int k = 0; k < spots.Length; k++)
        {
            int i = spots[k];
            double drop = Math.Abs((double)_g.Height[i] - were[k]);
            if (drop <= 0.004 || _g.Loose[i] <= 0f)
                continue;
            var pos = Origin + new Vector3((float)((i % _g.Side - _g.Cells * 0.5) * _g.CellSize), _g.Height[i],
                (float)((i / _g.Side - _g.Cells * 0.5) * _g.CellSize));
            EmitSignal(SignalName.Slid, pos, drop, MaterialAt(pos));
        }
        return passes;
    }

    public int SettleFully(int maxPasses) => _queue.Finish(maxPasses);

    /// <summary>The slopes that soil stands at have changed: checks the worked ground again.</summary>
    public void Recheck() => _queue.Recheck(_worked);

    public void Sweep(double budgetMs) => _queue.Sweep(budgetMs);

    public bool Settling() => _queue.Settling;

    /// <summary>For the F3 overlay: the size of the region being settled, regions and columns.</summary>
    public Vector4I SettlingNow() => new Vector4I(_queue.Active.W, _queue.Active.H, _queue.Regions, _queue.Columns);

    // Drawing.

    /// <summary>Starts a frame, and returns the chunks to draw again, in order (see ChunkQueue).</summary>
    public int[] ChunksToDraw(Vector3 camera)
    {
        _chunks.Frame++;
        var c = ToColumns(camera);
        return _chunks.InOrder(c.X, c.Y);
    }

    public void ChunkDrawn(int chunk) => _chunks.Drawn(chunk);

    /// <summary>How many chunks are waiting to be drawn, and for how many frames the oldest has.</summary>
    public Vector2I ChunksWaiting() => new Vector2I(_chunks.Count, _chunks.Wait());

    /// <summary>The heights of a chunk's columns, for its collision shape.</summary>
    public float[] ChunkHeights(int chunk) => Heights(ToRect(_chunks.Columns(chunk)));

    /// <summary>
    /// The mesh of a chunk with a vertex every step columns. Returns [vertices, normals, colours,
    /// uvs, whether there is loose soil in it], and with textured also the colours and uvs of the
    /// grid as the bytes of an RGBA8 and an RG8 picture.
    /// </summary>
    public Godot.Collections.Array ChunkMesh(int chunk, int step, bool textured)
    {
        var first = _chunks.Columns(chunk);
        int side = _chunkCells / step + 1;
        var s = ChunkCore.Build(_g, _look, first.X, first.Z, side, step);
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

    // Keeping the ground, and putting it back.

    /// <summary>Remembers the ground as it is now, for Restore.</summary>
    public void Remember()
    {
        Keep(ref _start, ref _startTime);
        KeepForSaving();  // so that the first save doesn't have to copy the whole site
    }

    /// <summary>
    /// Brings copy up to date with the ground, given when that was last done. Only what has changed
    /// since is copied, so this takes no time to speak of.
    /// </summary>
    private void Keep(ref GroundCopy copy, ref long time)
    {
        var changed = _chunks.Changed(ref time);
        if (copy == null)
            copy = new GroundCopy(_g);
        else
            foreach (int c in changed)
                copy.Take(_g, _chunks.Columns(c));
        copy.TakeSlopes(_g);
        copy.Worked = _worked;
    }

    /// <summary>
    /// Puts the ground back as it was at Remember, at rest. Only the chunks that have changed since
    /// are touched and drawn again. Call Recheck after this if it is wetter or drier now.
    /// </summary>
    public void Restore()
    {
        foreach (int c in _chunks.Changed(ref _startTime))
        {
            _start.PutBack(_g, _chunks.Columns(c));
            _chunks.Add(c);
        }
        _start.PutBackSlopes(_g);
        _chunks.Changed(ref _startTime);  // those are as they were at Remember
        _queue.Clear();
        _worked = _start.Worked;
    }

    /// <summary>Keeps the ground as it is now for Save.</summary>
    public void KeepForSaving()
    {
        lock (_saving)  // the last one may still be on its way to a file
            Keep(ref _toSave, ref _toSaveTime);
    }

    /// <summary>
    /// Writes the ground as it was at KeepForSaving into state. That is a lot to copy: call it on
    /// another thread.
    /// </summary>
    public void Save(Godot.Collections.Dictionary state)
    {
        // Until the garbage is collected, state would keep all of it.
        using (state)
            lock (_saving)
                GroundFile.Save(_toSave, _g.CellSize, state);
    }

    public bool Fits(Godot.Collections.Dictionary state)
    {
        using (state)
            return GroundFile.Fits(_g, state);
    }

    /// <summary>
    /// Puts back ground from Save, which it has to fit, and draws the chunks again that aren't as
    /// they were. Call Recheck after this: soil that was still sliding carries on.
    /// </summary>
    public void Load(Godot.Collections.Dictionary state)
    {
        using (state)
        {
            GroundFile.Load(_g, state);
            _worked = ToGrid(state["disturbed"].AsRect2I());
        }
        _queue.Clear();
        var before = _chunks.Changed(ref _startTime);
        for (int c = 0; c < _chunks.PerSide * _chunks.PerSide; c++)
            if (before.Contains(c) || _start.Differs(_g, _chunks.Columns(c)))
                _chunks.Add(c);
    }

    // The numbers themselves. Each call copies what it returns, so ask for a lot at once and not
    // often.

    /// <summary>Heights of the columns in rect, row by row.</summary>
    public float[] Heights(Rect2I rect)
    {
        var made = new float[rect.Size.X * rect.Size.Y];
        for (int z = 0; z < rect.Size.Y; z++)
            Array.Copy(_g.Height, (rect.Position.Y + z) * _g.Side + rect.Position.X, made, z * rect.Size.X, rect.Size.X);
        return made;
    }

    /// <summary>Whether all the columns in rect have their grass.</summary>
    public bool AllGrass(Rect2I rect)
    {
        for (int z = rect.Position.Y; z < rect.End.Y; z++)
            if (_g.Grass.AsSpan(z * _g.Side + rect.Position.X, rect.Size.X).Contains((byte)0))
                return false;
        return true;
    }

    /// <summary>
    /// All of one of the arrays of SoilGrid, by the name it has in a saved site. Changing this copy
    /// does nothing to the ground.
    /// </summary>
    public Variant All(string what) => Find(what) is float[] f ? f : (byte[])Find(what);

    /// <summary>The numbers in that array at the given places.</summary>
    public float[] Read(string what, int[] at)
    {
        var made = new float[at.Length];
        var from = Find(what);
        for (int k = 0; k < at.Length; k++)
            made[k] = from is float[] f ? f[at[k]] : ((byte[])from)[at[k]];
        return made;
    }

    private Array Find(string what)
    {
        int k = Array.IndexOf(GroundFile.Names, what);
        return k >= 0 ? GroundFile.Arrays(_g)[k]
            : what == "layer_mat" ? _g.LayerMat : throw new ArgumentException($"The ground has no {what}");
    }

    /// <summary>Loose soil in some columns (m^3), of one material or (-1) of all.</summary>
    public double LooseVolume(int[] columns, int material)
    {
        double sum = 0.0;
        foreach (int i in columns)
            sum += material < 0 ? _g.Loose[i] : _g.LooseMat[i * 4 + material] * (1.0 + _rules.Swell[material]);
        return sum * _g.CellArea;
    }

    /// <summary>What layer k of a column is made of: see SoilGrid.LayerMix.</summary>
    public double[] LayerMix(int column, int k) => ToArray(_g.LayerMix(column, k));

    private static double[] ToArray(Vector256<double> v) => new[] { v[0], v[1], v[2], v[3] };

    public double TotalVolume() => _g.TotalVolume();

    public double SoilVolume() => _g.SoilVolume();

    public double[] LooseVolumes() => ToArray(_g.LooseVolumes());

    // Single columns, for tests.

    public double Value(string what, int at) => Convert.ToDouble(Find(what).GetValue(at));

    /// <summary>Changes a number. Call Touch when the ground is as it should be.</summary>
    public void SetValue(string what, int at, double value)
    {
        if (Find(what) is float[] f)
            f[at] = (float)value;
        else
            ((byte[])Find(what))[at] = (byte)value;
    }

    public int NativeAt(int column, double y) => _g.MaterialAt(column, y);

    public void Compact(int column, double to) => _g.Compact(column, to);

    public double LooseYield(int column, double t) => _g.LooseYield(column, t);

    /// <summary>Takes t metres off a column and returns the thickness of each material.</summary>
    public double[] Remove(int column, double t) => ToArray(_g.Remove(column, t).Soil);

    /// <summary>Lays loose soil on a column: how thick each material was in the ground.</summary>
    public void Put(int column, double[] add) => _g.Put(column, Vector256.Create(add));
}
