using System;
using Godot;
using DiggerGame;
using static DiggerGame.SynthParts;

/// <summary>
/// Makes a machine's sound, sample by sample, from its EngineVoice (engine_voice.gd):
///
/// - Exhaust: every cylinder's firing is a puff that rings the pipe and silencer (three
///   resonators). Most of a puff is the roar of rough, uneven burning, not a clean note, and no
///   two are the same size or quite on time. Without that it is a buzzer, not a diesel.
/// - Clatter: the knock of each firing, and the valve gear and injectors rattling away at
///   random all the time, ringing the engine block. And fan roar with the revs.
/// - Hydraulics: the pump's whine follows the engine and gets louder with the oil flow; the
///   valves hiss, and squeal when a relief valve blows.
/// - A roller's drum: the thud of its shaking weight.
///
/// What the machine does to the ground is GroundSynth.cs. Neither plays anything itself: see
/// MachineAudio (machine_audio.gd).
/// </summary>
public partial class MachineSynth : RefCounted
{
    private const int PumpSize = 4096;
    private const double DrumHz = 31.0;  // rollers shake at about 30 Hz
    // Of a firing's size and timing, how much is luck (GUESSES, until the sound was as irregular
    // as recordings of real diesels).
    private const double UnevenSize = 0.4;
    private const double UnevenTime = 0.05;
    private const double Roar = 0.33;     // of the burning, against the clean puff
    private const double Rattle = 0.9;
    private const double Rattles = 14.0;  // knocks from the valve gear in one turn of the engine
    private const double Volume = 0.52;   // of everything, before the soft clip

    /// <summary>What the engine is doing now, from EngineRevs (engine_revs.gd).</summary>
    public double Rpm { get; set; }
    public double Fuel { get; set; }
    /// <summary>What the machine is doing now, 0..1. Set before Advance.</summary>
    public double Flow { get; set; }
    public double Relief { get; set; }
    public double Drum { get; set; }
    /// <summary>0..1: fades the machine in and out.</summary>
    public double Gain { get; set; } = 1.0;

    // From the EngineVoice.
    private double _workRpm, _level, _grit;
    private double _fanLevel, _pumpLevel, _hissLevel, _turboLevel;
    private double[] _sizes;  // strength of each cylinder, and null until there is a voice
    private readonly double[] _pumpWave = new double[PumpSize];  // one turn of the pump

    // The levels above, eased.
    private double _flow, _relief, _drum;
    private Glide _all, _puffs, _fans, _pumps, _hiss, _turbos;

    // Oscillators and filters.
    private Resonator _pipe0, _pipe1, _pipe2, _block0, _block1;
    private int _at;          // in the noise
    private double _fire;     // how far to the next firing
    private double _due = 1.0;  // when the next cylinder fires, in firings
    private int _cylinder;
    private double _puff, _puffMean, _knock, _burst, _grain, _tick, _fan, _lastNoise;
    private double _pumpAt, _turboPhase, _squealPhase, _shake;

    /// <summary>Changes to another machine: voice is its EngineVoice.</summary>
    public void SetVoice(GodotObject voice)
    {
        _workRpm = Number(voice, "work_rpm");
        _level = Number(voice, "level");
        _grit = Number(voice, "grit");
        _fanLevel = Number(voice, "fan_level");
        _pumpLevel = Number(voice, "pump_level");
        _hissLevel = Number(voice, "hiss_level");
        _turboLevel = Number(voice, "turbo_level");
        _flow = _relief = _drum = 0.0;

        double uneven = Number(voice, "uneven");
        var rng = new RandomNumberGenerator { Seed = 7 };
        _sizes = new double[(int)Number(voice, "cylinders")];
        for (int k = 0; k < _sizes.Length; k++)
            _sizes[k] = 1.0 + rng.RandfRange((float)-uneven, (float)uneven);
        _sizes[0] = 1.0 + uneven;
        _cylinder %= _sizes.Length;

        // The pump's pistons aren't all alike either.
        double teeth = Number(voice, "pump_teeth");
        for (int k = 0; k < PumpSize; k++)
        {
            double turn = Math.Tau * k / PumpSize;
            double a = turn * teeth;
            _pumpWave[k] = (Math.Sin(a) + 0.5 * Math.Sin(a * 2.0 + 0.6) + 0.3 * Math.Sin(a * 3.0 + 1.9))
                * (1.0 + 0.2 * Math.Sin(turn));
        }

        float[] pipeHz = Numbers(voice, "pipe_hz"), pipeLevel = Numbers(voice, "pipe_level");
        _pipe0.Tune(pipeHz[0], pipeHz[0] * 0.7, pipeLevel[0]);
        _pipe1.Tune(pipeHz[1], pipeHz[1] * 0.7, pipeLevel[1]);
        _pipe2.Tune(pipeHz[2], pipeHz[2] * 0.7, pipeLevel[2]);
        double knockHz = Number(voice, "knock_hz"), knockLevel = Number(voice, "knock_level");
        _block0.Tune(knockHz, knockHz * 0.8, knockLevel);
        _block1.Tune(knockHz * 2.3, knockHz * 1.6, knockLevel * 0.3);
    }

    /// <summary>Catches up with what the machine has been doing for delta seconds.</summary>
    public void Advance(double delta)
    {
        _flow = Lerp(_flow, Flow, Math.Clamp(delta * 10.0, 0.0, 1.0));
        _relief = Lerp(_relief, Relief, Math.Clamp(delta * 14.0, 0.0, 1.0));
        _drum = Lerp(_drum, Drum, Math.Clamp(delta * 6.0, 0.0, 1.0));
    }

    /// <summary>
    /// Makes the next so many samples, the same left and right. The sound of ground, if it isn't
    /// null, is added under them.
    /// </summary>
    public Vector2[] Render(int frames, GroundSynth ground)
    {
        var made = new Vector2[Math.Max(frames, 0)];
        if (frames <= 0 || _sizes == null)
            return made;
        ReadOnlySpan<float> bed = ground == null ? new float[frames] : ground.Render(frames);
        double fast = Math.Clamp(Rpm / _workRpm, 0.0, 1.3);

        // Local copies: the compiler can keep those in registers.
        Glide level = _all, puffLevel = _puffs, fanLevel = _fans, pumpLevel = _pumps, hissLevel = _hiss,
            turboLevel = _turbos;
        level.To(Gain * _level * Volume, frames);
        puffLevel.To((0.25 + 0.85 * Fuel) * (0.75 + 0.25 * fast), frames);
        fanLevel.To(_fanLevel * fast * fast, frames);
        pumpLevel.To(_pumpLevel * (0.12 + 0.88 * _flow) * fast, frames);
        hissLevel.To(_hissLevel * (0.25 * _flow + _relief), frames);
        turboLevel.To(_turboLevel * Fuel * fast * fast, frames);
        double squealLevel = _relief * _relief * 0.05;
        double drumLevel = _drum * 0.6;

        float[] noise = NoiseTable;
        double[] pumpWave = _pumpWave;
        Resonator pipe0 = _pipe0, pipe1 = _pipe1, pipe2 = _pipe2, block0 = _block0, block1 = _block1;
        int at = _at;
        double fire = _fire, due = _due;
        double puff = _puff, puffMean = _puffMean, knock = _knock, burst = _burst, grain = _grain, tick = _tick;
        double fan = _fan, last = _lastNoise;
        double pumpAt = _pumpAt, turbo = _turboPhase, squeal = _squealPhase, shake = _shake;

        double grit = _grit;
        double tone = 1.0 - grit * 0.35;
        double fireStep = Rpm / 120.0 * _sizes.Length / Rate;
        double pumpStep = Rpm / 60.0 / Rate * PumpSize;
        double turboStep = Math.Tau * (1900.0 + 1500.0 * Fuel * fast) / Rate;
        double squealStep = Math.Tau * (1750.0 + 250.0 * fast) / Rate;
        double puffFade = Fade(0.0009);
        double knockFade = Fade(0.003);
        double tickFade = Fade(0.0012);
        // The roar lasts through much of the stroke, and never quite stops.
        double burstFade = Math.Exp(-fireStep / 0.45);
        double roarBed = 0.22 * grit;
        double rattleOdds = 1.0 - 2.0 * Rattles * Rpm / 60.0 / Rate;  // of noise in -1..1

        for (int i = 0; i < made.Length; i++)
        {
            at = (at + 1) & NoiseMask;
            double n = noise[at];
            double puffing = puffLevel.Next();
            fire += fireStep;
            if (fire >= due)
            {
                fire -= 1.0;  // late or early, but the next is back on the beat
                _cylinder = (_cylinder + 1) % _sizes.Length;
                double luck = noise[(at * 7) & NoiseMask];
                due = 1.0 + UnevenTime * grit * noise[(at * 5) & NoiseMask];
                double hit = _sizes[_cylinder] * (1.0 + UnevenSize * grit * luck) * puffing;
                puff += hit;
                burst += hit;
                knock += hit * (1.0 + 0.6 * grit * n);
                if (_cylinder == 0)
                    at = (at + (int)(GD.Randi() % 97)) & NoiseMask;  // so the noise never repeats
            }
            burst *= burstFade;
            grain += (n - grain) * 0.35;
            puff *= puffFade;
            knock *= knockFade;
            puffMean += (puff - puffMean) * 0.002;
            double push = (puff - puffMean) * tone + grain * (burst + roarBed) * grit * Roar;
            double exhaust = pipe0.Next(push) + pipe1.Next(push) + pipe2.Next(push);

            tick *= tickFade;
            if (noise[(at + 20011) & NoiseMask] > rattleOdds)
                tick += (0.3 + Math.Abs(grain)) * puffing;
            double hard = n * (knock + tick * Rattle + roarBed * puffing);
            double clatter = block0.Next(hard) + block1.Next(hard);

            fan += (n - fan) * 0.12;
            pumpAt += pumpStep;
            if (pumpAt >= PumpSize)
                pumpAt -= PumpSize;
            double s = exhaust * 1.5 + clatter * 1.7 + fan * fanLevel.Next() * 0.5
                + pumpWave[(int)pumpAt] * pumpLevel.Next() * 0.18 + (n - last) * hissLevel.Next() * 0.09;
            last = n;
            double whistle = turboLevel.Next();
            if (whistle > 0.001)
            {
                turbo += turboStep;
                s += Math.Sin(turbo) * whistle * 0.12;
            }
            if (squealLevel > 0.0005)
            {
                squeal += squealStep;
                s += Math.Sin(squeal + 2.5 * fan) * squealLevel;
            }
            if (drumLevel > 0.001)
            {
                shake += DrumHz / Rate;
                if (shake >= 1.0)
                    shake -= 1.0;
                // A heavy thump each turn, with the frame rattling along.
                double t = 1.0 - shake;
                s += (Math.Sin(Math.Tau * shake) * 0.5 + Math.Sin(Math.Tau * shake * 3.0) * 0.35 * t
                    + n * t * t * t * t * 0.22) * drumLevel;
            }
            float sample = (float)Math.Tanh(s * level.Next() + bed[i]);
            made[i] = new Vector2(sample, sample);
        }

        _all = level;
        _puffs = puffLevel;
        _fans = fanLevel;
        _pumps = pumpLevel;
        _hiss = hissLevel;
        _turbos = turboLevel;
        _pipe0 = pipe0;
        _pipe1 = pipe1;
        _pipe2 = pipe2;
        _block0 = block0;
        _block1 = block1;
        _at = at;
        _fire = fire;
        _due = due;
        _puff = puff;
        _puffMean = puffMean;
        _knock = knock;
        _burst = burst;
        _grain = grain;
        _tick = tick;
        _fan = fan;
        _lastNoise = last;
        _pumpAt = pumpAt;
        _turboPhase = turbo % Math.Tau;
        _squealPhase = squeal % Math.Tau;
        _shake = shake;
        return made;
    }
}
