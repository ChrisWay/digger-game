using System;
using System.Linq;
using Godot;
using DiggerGame;
using static DiggerGame.SynthParts;

/// <summary>
/// Makes the sound of the ground being worked and driven on, to go under a machine's own sound
/// (see MachineSynth.cs):
///
/// - Loose soil landing and sliding: a shower of grains hitting each other. Sand is so many tiny
///   ones that it hisses, gravel is fewer, hard and bright, topsoil crumbles and clay comes in
///   dull lumps. Damp soil is duller and quieter.
/// - Cutting: a deep growl that comes in heaves as lumps of ground tear loose, with a little grit
///   on top. Only gravel crackles: anything else that does sounds like paper being crumpled.
/// - Steel: the bucket or blade rings with what it cuts, and a truck's empty body booms when soil
///   drops in.
/// - Running gear: each bar of a track or tyre as it comes down. Steel tracks clank and now and
///   then squeak, rubber ones thrum.
/// - Knocks: a thud when the bucket or the machine comes down.
///
/// Arrays of four are one for each soil: topsoil, clay, sand and gravel (soil.gd).
/// </summary>
public partial class GroundSynth : RefCounted
{
    private const int Soils = 4;

    // All GUESSES set by looking at the spectrum: pitch of the grains (Hz) and how wide a band
    // they fill, how many a second when there is plenty moving, how long each lasts (s), how much
    // bigger the odd one is (stones, which make it crackle), the steady hiss between them, the low
    // rumble under them, and how loud it all is.
    private static readonly double[] GrainHz = { 520.0, 300.0, 2600.0, 2700.0 };
    private static readonly double[] GrainWidth = { 1.4, 1.2, 1.3, 0.55 };
    private static readonly double[] Grains = { 900.0, 110.0, 5000.0, 300.0 };
    private static readonly double[] GrainTime = { 0.003, 0.014, 0.0006, 0.0011 };
    private static readonly double[] Stones = { 0.8, 0.8, 0.0, 2.6 };
    private static readonly double[] Hiss = { 0.2, 0.08, 1.0, 0.05 };
    private static readonly double[] Rumble = { 0.7, 1.1, 0.35, 0.8 };
    private static readonly double[] Loud = { 0.42, 0.85, 0.13, 0.75 };

    // Cutting. GUESSES. Pitch of the growl (Hz), how many lumps tear loose a second at a good
    // speed, how long each lasts (s), how much of the growl goes on between them, the pitch and
    // level of the grit, how much of the shower of grains is heard with it, and how loud it all is.
    private static readonly double[] CutHz = { 280.0, 200.0, 420.0, 300.0 };
    private static readonly double[] CutLumps = { 9.0, 5.0, 6.0, 13.0 };
    private static readonly double[] CutTime = { 0.075, 0.13, 0.12, 0.05 };
    private static readonly double[] CutSteady = { 0.25, 0.18, 0.7, 0.25 };
    private static readonly double[] GritHz = { 900.0, 600.0, 1900.0, 1700.0 };
    private static readonly double[] Grit = { 0.3, 0.16, 0.85, 0.25 };
    private static readonly double[] CutGrains = { 0.0, 0.0, 0.0, 0.9 };
    private static readonly double[] CutLoud = { 2.9, 3.2, 0.95, 1.8 };

    // Volume of soil landing (m^3/s), and speeds of banks sliding and of scraping (m/s), that
    // count as plenty.
    private const double PlentyLanding = 0.12;
    private const double PlentySliding = 0.8;
    private const double PlentyScraping = 0.9;
    // Most that several things at once add up to.
    private const double Most = 1.6;

    // For each GroundMarks.Kind (ground_marks.gd): pitch of a bar coming down (Hz), how long it
    // rings as a share of a cycle-wide band, how long the blow is (s), how loud, and the rumble of
    // rolling along. GUESSES.
    private static readonly double[] BarHz = { 240.0, 1150.0, 170.0, 110.0 };
    private static readonly double[] BarWidth = { 0.9, 0.22, 0.9, 1.0 };
    private static readonly double[] BarTime = { 0.008, 0.003, 0.012, 0.02 };
    private static readonly double[] BarLoud = { 2.5, 2.8, 0.75, 0.0 };
    private static readonly double[] RollLoud = { 0.8, 1.2, 0.7, 3.0 };
    private const int SteelTrack = 1;
    // Chance of a steel track squeaking as a bar comes down.
    private const double Squeaks = 0.07;

    private const double Volume = 0.5;

    /// <summary>What is going on now (see GroundNoise in ground_noise.gd). Set before Advance.</summary>
    public float[] Scrape { get; set; } = new float[Soils];
    public double Firm { get; set; }
    public float[] Rolling { get; set; } = new float[2];
    public double Scuff { get; set; }
    public int On { get; set; }
    /// <summary>How wet the ground is, 0..1.</summary>
    public double Wet { get; set; }

    /// <summary>What it runs on, a GroundMarks.Kind, and from one bar of that to the next, m.</summary>
    public int Tread { get; private set; } = 2;
    private double _barPitch = 0.15;
    // From the EngineVoice.
    private double _shellHz = 700.0, _shellLevel = 0.5, _thudHz = 75.0;

    // Since the last Advance.
    private readonly double[] _landed = new double[Soils];
    private readonly double[] _slid = new double[Soils];
    private double _inTruck;

    // Levels now.
    private readonly double[] _scraping = new double[Soils];
    private readonly double[] _landingRate = new double[Soils];  // m^3/s
    private readonly double[] _slidingRate = new double[Soils];  // m/s
    private double _truckRate;
    private readonly double[] _soil = new double[Soils];
    private readonly double[] _roll = new double[2];
    private double _scuff, _cutting, _rumble;
    // And as they glide over a block.
    private readonly Glide[] _soilGlide = new Glide[Soils];
    private Glide _cutGlide, _rumbleGlide;

    // What is made in a block: all of it, what shakes the bucket and what falls in a truck.
    private float[] _bed = Array.Empty<float>();
    private float[] _steel = Array.Empty<float>();
    private float[] _tin = Array.Empty<float>();

    // Oscillators and filters.
    private readonly RandomNumberGenerator _rng = new RandomNumberGenerator();
    private readonly double[] _grain = new double[Soils];
    private readonly Resonator[] _soilRing = new Resonator[Soils];
    private Resonator _growlRing, _gritRing;
    private double _dull;
    private double _lump;      // how much is tearing loose
    private double _lumpSoft;  // the same without the hard edge
    private double _lumpPitch = 1.0;
    private Resonator _shell0, _shell1, _tin0, _tin1, _bar0, _bar1;
    private double _bar;
    private double _left, _right = 0.5;  // the two sides are never quite in step
    private double _low, _low2;
    private double _thud, _thudPhase, _rattle;
    private double _squeak, _squeakHz = 1800.0, _squeakPhase;

    /// <summary>
    /// Changes to another machine's bucket and running gear: its EngineVoice, and the kind and
    /// pitch of its first GroundMarks.Tread.
    /// </summary>
    public void SetVoice(GodotObject voice, int tread, double barPitch)
    {
        _shellHz = Number(voice, "shell_hz");
        _shellLevel = Number(voice, "shell_level");
        _thudHz = Number(voice, "thud_hz");
        Tread = tread;
        _barPitch = barPitch;
        Array.Clear(_scraping);
        Array.Clear(_roll);
        _scuff = 0.0;
    }

    /// <summary>
    /// Soil landed: amounts m^3 of each kind, as loud as near (0..1). hollow is 1 for an empty
    /// steel truck body, 0 for the ground.
    /// </summary>
    public void SoilLanded(float[] amounts, double near, double hollow)
    {
        for (int m = 0; m < Soils; m++)
        {
            _landed[m] += amounts[m] * near;
            _inTruck += amounts[m] * near * hollow;
        }
    }

    /// <summary>A bank slid by drop m.</summary>
    public void SoilSlid(double drop, int material, double near) => _slid[material] += drop * near;

    /// <summary>Something came down, 0..1.</summary>
    public void Knock(double strength)
    {
        if (strength > _thud)
        {
            _thud = strength;
            _thudPhase = 0.0;
            _rattle = strength;
        }
    }

    /// <summary>How loud each thing is now, 0 to about 1. For tests.</summary>
    public double Landing(int material) => Math.Sqrt(_landingRate[material] / PlentyLanding);
    public double Sliding(int material) => Math.Sqrt(_slidingRate[material] / PlentySliding);
    public double Truck() => Math.Sqrt(_truckRate / PlentyLanding);
    public double Scraping() => _scraping.Sum();
    public double RollSpeed() => (_roll[0] + _roll[1]) * 0.5;
    public double Thud() => _thud;

    /// <summary>Catches up with what has been happening for delta seconds.</summary>
    public void Advance(double delta)
    {
        double quick = Math.Clamp(delta * 18.0, 0.0, 1.0);
        // Soil arrives once a physics step, however often this is called.
        double slow = Math.Clamp(delta * 9.0, 0.0, 1.0);
        double perSecond = 1.0 / Math.Max(delta, 0.001);
        for (int m = 0; m < Soils; m++)
        {
            double rub = Math.Pow(Math.Min(Scrape[m] / PlentyScraping, 1.2), 0.7) * Lerp(0.65, 1.0, Firm);
            _scraping[m] = Lerp(_scraping[m], rub, quick);
            _landingRate[m] = Lerp(_landingRate[m], _landed[m] * perSecond, slow);
            _slidingRate[m] = Lerp(_slidingRate[m], _slid[m] * perSecond, slow);
            _landed[m] = 0.0;
            _slid[m] = 0.0;
        }
        _truckRate = Lerp(_truckRate, _inTruck * perSecond, slow);
        _inTruck = 0.0;
        for (int side = 0; side < 2; side++)
            _roll[side] = Lerp(_roll[side], Math.Abs(Rolling[side]), quick);
        _scuff = Lerp(_scuff, Scuff, quick);

        double pace = Math.Sqrt(RollSpeed());
        _rumble = RollLoud[Tread] * Math.Min(pace * 0.5, 1.2);
        for (int m = 0; m < Soils; m++)
        {
            double underfoot = m == On ? Math.Min(pace * 0.35, 0.65) + Math.Min(_scuff, 1.0) * 0.6 : 0.0;
            _soil[m] = Math.Min(_scraping[m] * CutGrains[m] + Landing(m) + Sliding(m) + underfoot, Most)
                * Lerp(1.0, 0.6, Wet);
            if (_soil[m] < 0.004)
                _soil[m] = 0.0;
            _rumble += _soil[m] * Rumble[m];
        }
        if (_rumble <= 0.002)
            _rumble = 0.0;
        _cutting = Math.Min(Scraping(), 1.2);
        if (_cutting < 0.004)
            _cutting = 0.0;
    }

    /// <summary>True if there is anything to hear.</summary>
    public bool Active() => _rumble > 0.0 || _rumbleGlide.Target > 0.0 || _cutting > 0.0
        || _cutGlide.Target > 0.0 || _thud > 0.001 || _squeak > 0.001;

    /// <summary>Makes the next so many samples. The array is reused by the next call.</summary>
    public float[] Render(int frames)
    {
        frames = Math.Max(frames, 0);
        if (_bed.Length != frames)
        {
            _bed = new float[frames];
            _steel = new float[frames];
            _tin = new float[frames];
        }
        else
        {
            Array.Clear(_bed);
            Array.Clear(_steel);
            Array.Clear(_tin);
        }
        if (frames == 0 || !Active())
            return _bed;
        for (int m = 0; m < Soils; m++)
        {
            if (_soil[m] > 0.0 || _soilGlide[m].Target > 0.0)
                AddShower(m);
        }
        if (_cutting > 0.0 || _cutGlide.Target > 0.0)
            AddCutting();
        AddRest();
        return _bed;
    }

    /// <summary>Adds the grains of soil m, and what they do to the truck they land in.</summary>
    private void AddShower(int m)
    {
        float[] noise = NoiseTable, bed = _bed, tin = _tin;
        double busy = Math.Max(_soil[m], _soilGlide[m].Target);
        Glide level = _soilGlide[m];
        level.To(_soil[m], bed.Length);
        double odds = 1.0 - 2.0 * Grains[m] * Math.Clamp(busy, 0.15, 1.3) / Rate;
        double fade = Fade(GrainTime[m] * Lerp(1.0, 1.8, Wet));
        double hiss = Hiss[m], big = Stones[m], loud = Loud[m];
        Resonator ring = _soilRing[m];
        double hz = GrainHz[m] * Lerp(1.0, 0.65, Wet);
        ring.Tune(hz, hz * GrainWidth[m], 1.0);
        double grain = _grain[m];
        double onTin = 0.0;
        if (Landing(m) > 0.0)
        {
            double landing = 0.0;
            for (int k = 0; k < Soils; k++)
                landing += Landing(k);
            onTin = 1.7 * Truck() / Math.Max(landing, 0.05);
        }
        int at = SomewhereInNoise();
        int other = at + 1 + (int)(_rng.Randi() % 9973);
        for (int i = 0; i < bed.Length; i++)
        {
            double n = noise[(at + i) & NoiseMask];
            grain *= fade;
            if (noise[(other + i * 3) & NoiseMask] > odds)
                grain += 0.4 + big * n * n * n * n;  // mostly small, now and then a big one
            double x = n * (grain + hiss) * level.Next() * loud;
            bed[i] += (float)ring.Next(x);
            tin[i] += (float)(x * onTin);
        }
        _soilGlide[m] = level;
        _soilRing[m] = ring;
        _grain[m] = grain;
    }

    private int SomewhereInNoise() => (int)(_rng.Randi() & NoiseMask);

    /// <summary>Average of values over the soils being cut.</summary>
    private double OfCut(double[] values)
    {
        double sum = 0.0, all = 0.0;
        for (int m = 0; m < Soils; m++)
        {
            sum += values[m] * _scraping[m];
            all += _scraping[m];
        }
        return all > 0.0 ? sum / all : values[On];
    }

    /// <summary>
    /// Adds the bucket or blade cutting through the ground, as a blend of the soils being cut, and
    /// what that does to its steel.
    /// </summary>
    private void AddCutting()
    {
        float[] noise = NoiseTable, bed = _bed, steel = _steel;
        double loud = OfCut(CutLoud) * Lerp(1.0, 0.8, Wet);
        Glide level = _cutGlide;
        level.To(_cutting, bed.Length);
        double odds = OfCut(CutLumps) * Lerp(0.4, 1.2, Math.Min(_cutting, 1.0)) / Rate;
        double fade = Fade(OfCut(CutTime));
        double steady = OfCut(CutSteady);
        double hz = OfCut(CutHz) * Lerp(1.0, 0.8, Wet);
        double gritHz = OfCut(GritHz);
        Resonator growl = _growlRing, grit = _gritRing;
        growl.Tune(hz * _lumpPitch, hz * _lumpPitch * 1.1, 2.4);
        grit.Tune(gritHz, gritHz * 1.3, OfCut(Grit) * Lerp(1.0, 0.5, Wet));
        double smooth = Math.Min(Math.Tau * hz * 2.2 / Rate, 0.9);
        double dull = _dull, lump = _lump, soft = _lumpSoft;
        int at = SomewhereInNoise();
        int other = at + 1 + (int)(_rng.Randi() % 9973);
        double next = -Math.Log(1.0 - _rng.Randf()) / odds;
        for (int i = 0; i < bed.Length; i++)
        {
            lump *= fade;
            next -= 1.0;
            if (next <= 0.0)
            {
                next = -Math.Log(1.0 - _rng.Randf()) / odds;
                double size = _rng.Randf();
                lump = Math.Max(lump, 0.35 + 1.1 * size * size);
                _lumpPitch = 1.25 - 0.5 * size;  // big lumps are deeper
            }
            soft += (lump - soft) * 0.008;
            double heave = (steady + soft) * level.Next() * loud;
            dull += (growl.Next(noise[(at + i) & NoiseMask]) - dull) * smooth;
            double s = (dull + grit.Next(noise[(other + i * 3) & NoiseMask])) * heave;
            bed[i] += (float)s;
            steel[i] += (float)(s * 0.25);
        }
        _cutGlide = level;
        _growlRing = growl;
        _gritRing = grit;
        _dull = dull;
        _lump = lump;
        _lumpSoft = soft;
    }

    /// <summary>Adds everything that isn't soil, and sets the volume of it all.</summary>
    private void AddRest()
    {
        float[] noise = NoiseTable, bed = _bed, steel = _steel, tin = _tin;
        Glide rumble = _rumbleGlide;
        rumble.To(_rumble, bed.Length);
        // The bucket: two notes of a stiff steel shell.
        Resonator shell0 = _shell0, shell1 = _shell1;
        shell0.Tune(_shellHz, _shellHz * 0.12, _shellLevel * 2.2);
        shell1.Tune(_shellHz * 2.7, _shellHz * 2.7 * 0.09, _shellLevel * 2.2);
        // The truck's body: a big thin box.
        Resonator tin0 = _tin0, tin1 = _tin1;
        tin0.Tune(165.0, 165.0 * 0.12, 4.0);
        tin1.Tune(430.0, 430.0 * 0.07, 4.5);
        Resonator bar0 = _bar0, bar1 = _bar1;
        double barHz = BarHz[Tread], barWidth = BarWidth[Tread];
        bar0.Tune(barHz, barHz * barWidth, 3.0);
        bar1.Tune(barHz * 2.4, barHz * 2.4 * barWidth * 0.8, 1.6);

        double bar = _bar, barFade = Fade(BarTime[Tread]), left = _left, right = _right;
        double leftStep = _roll[0] / _barPitch / Rate, rightStep = _roll[1] / _barPitch / Rate;
        double low = _low, low2 = _low2;
        double thud = _thud, thudFade = Fade(0.07 * Math.Sqrt(90.0 / _thudHz)), thudPhase = _thudPhase;
        double rattle = _rattle, rattleFade = Fade(0.03);
        double squeak = _squeak, squeakFade = Fade(0.05), squeakPhase = _squeakPhase;
        int at = SomewhereInNoise();
        for (int i = 0; i < bed.Length; i++)
        {
            double n = noise[(at + i) & NoiseMask];
            low += (n - low) * 0.035;
            low2 += (low - low2) * 0.05;
            double s = bed[i] + low2 * rumble.Next() * 2.6;

            double x = steel[i] + n * rattle * 0.9;
            s += shell0.Next(x) + shell1.Next(x);
            s += tin0.Next(tin[i]) + tin1.Next(tin[i]);

            left += leftStep;
            right += rightStep;
            if (left >= 1.0 || right >= 1.0)
            {
                double speed = left >= 1.0 ? _roll[0] : _roll[1];
                if (left >= 1.0)
                    left -= 1.0;
                if (right >= 1.0)
                    right -= 1.0;
                // Uneven ground: no two bars come down alike.
                bar += BarLoud[Tread] * Math.Min(Math.Sqrt(speed), 1.3) * _rng.RandfRange(0.35f, 1f);
                if (Tread == SteelTrack && _rng.Randf() < Squeaks * (1.0 + 3.0 * Math.Min(_scuff, 1.0)))
                {
                    squeak = _rng.RandfRange(0.3f, 1f);
                    _squeakHz = _rng.RandfRange(1300f, 2300f);
                }
            }
            bar *= barFade;
            s += bar0.Next(n * bar) + bar1.Next(n * bar);

            if (thud > 0.001)
            {
                thud *= thudFade;
                rattle *= rattleFade;
                thudPhase += Math.Tau * _thudHz * (0.8 + 0.9 * thud) / Rate;
                s += Math.Sin(thudPhase) * thud * 1.1 + (low2 * 5.0 + low * 2.5) * thud;
            }
            if (squeak > 0.001)
            {
                squeak *= squeakFade;
                squeakPhase += Math.Tau * _squeakHz * (1.0 + 0.12 * squeak) / Rate;
                s += Math.Sin(squeakPhase) * squeak * (1.0 - squeak) * 0.16;
            }
            bed[i] = (float)(s * Volume);
        }
        _rumbleGlide = rumble;
        _shell0 = shell0;
        _shell1 = shell1;
        _tin0 = tin0;
        _tin1 = tin1;
        _bar0 = bar0;
        _bar1 = bar1;
        _bar = bar;
        _left = left;
        _right = right;
        _low = low;
        _low2 = low2;
        _thud = thud > 0.001 ? thud : 0.0;
        _thudPhase = thudPhase % Math.Tau;
        _rattle = rattle;
        _squeak = squeak;
        _squeakPhase = squeakPhase % Math.Tau;
    }
}
