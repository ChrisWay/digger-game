using System;
using Godot;

namespace DiggerGame
{
    /// <summary>What MachineSynth.cs and GroundSynth.cs are both made of.</summary>
    public static class SynthParts
    {
        public const double Rate = 22050.0;  // samples a second
        public const int NoiseMask = 65535;

        /// <summary>
        /// 65536 random numbers in -1..1, quicker to look up than to make. Index it with
        /// NoiseMask.
        /// </summary>
        public static readonly float[] NoiseTable = MakeNoise();

        private static float[] MakeNoise()
        {
            var rng = new RandomNumberGenerator { Seed = 1 };
            var noise = new float[NoiseMask + 1];
            for (int k = 0; k < noise.Length; k++)
                noise[k] = rng.RandfRange(-1f, 1f);
            return noise;
        }

        /// <summary>How much is left a sample later of something that fades over seconds.</summary>
        public static double Fade(double seconds) => Math.Exp(-1.0 / (seconds * Rate));

        public static double Lerp(double from, double to, double by) => from + (to - from) * by;

        /// <summary>A number from an EngineVoice (engine_voice.gd).</summary>
        public static double Number(GodotObject voice, string name) => Read(voice, name).AsDouble();

        /// <summary>A list of numbers from an EngineVoice.</summary>
        public static float[] Numbers(GodotObject voice, string name) => Read(voice, name).AsFloat32Array();

        private static Variant Read(GodotObject voice, string name)
        {
            Variant value = voice.Get(name);
            if (value.VariantType == Variant.Type.Nil)
                throw new ArgumentException($"EngineVoice has no {name}");
            return value;
        }
    }

    /// <summary>Something that rings at one pitch when it is struck or fed noise.</summary>
    public struct Resonator
    {
        private double _gain, _c1, _c2;
        private double _y, _z;  // the last two samples

        /// <summary>
        /// Sets the pitch, and how wide a band around it rings (both Hz), with a peak gain of
        /// about gain. What is already ringing goes on.
        /// </summary>
        public void Tune(double hz, double width, double gain)
        {
            double r = Math.Exp(-Math.PI * width / SynthParts.Rate);
            double w = Math.Tau * hz / SynthParts.Rate;
            _gain = (1.0 - r * r) * Math.Sin(w) * gain;
            _c1 = 2.0 * r * Math.Cos(w);
            _c2 = r * r;
        }

        public double Next(double x)
        {
            double y = _gain * x + _c1 * _y - _c2 * _z;
            _z = _y;
            _y = y;
            return y;
        }
    }

    /// <summary>
    /// A level that glides over each block of samples from where it was to where it should be,
    /// because a jump would click.
    /// </summary>
    public struct Glide
    {
        private double _at, _step;

        /// <summary>Where it is by the end of the block.</summary>
        public double Target { get; private set; }

        public void To(double level, int frames)
        {
            _at = Target;
            Target = level;
            _step = (level - _at) / frames;
        }

        public double Next() => _at += _step;
    }
}
