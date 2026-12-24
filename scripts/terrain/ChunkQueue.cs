// Which chunks have to be drawn again. No Godot types, like SoilGrid.cs.

using System;
using System.Collections.Generic;

namespace DiggerGame
{
    public class ChunkQueue
    {
        private readonly int _size;
        private readonly Dictionary<int, int> _waiting = new Dictionary<int, int>();  // and since which frame
        private readonly long[] _changed;  // when each last did, by _clock
        private long _clock = 1;

        /// <summary>Chunks along each side.</summary>
        public readonly int PerSide;
        public int Frame;

        public ChunkQueue(int cells, int size)
        {
            _size = size;
            PerSide = cells / size;
            _changed = new long[PerSide * PerSide];
        }

        public int Count => _waiting.Count;

        /// <summary>
        /// Queues the chunks that show any of rect (in columns). Each edit marks only its own, so a
        /// blade in front of the machine and a bucket behind it don't drag in every chunk between
        /// them.
        /// </summary>
        public void Add(GridRect rect)
        {
            // Normals depend on neighbours, so widen by one when picking chunks.
            var r = rect.Grow(1);
            for (int z = Chunk(r.Z); z <= Chunk(r.EndZ - 1); z++)
                for (int x = Chunk(r.X); x <= Chunk(r.EndX - 1); x++)
                    Add(z * PerSide + x);
        }

        private int Chunk(int column) => Math.Clamp(column / _size, 0, PerSide - 1);

        /// <summary>Queues a chunk. If it is waiting already, it keeps its place.</summary>
        public void Add(int chunk)
        {
            _changed[chunk] = _clock;
            _waiting.TryAdd(chunk, Frame);
        }

        /// <summary>The columns of a chunk, with the ones it shares with the next.</summary>
        public GridRect Columns(int chunk) =>
            new GridRect(chunk % PerSide * _size, chunk / PerSide * _size, _size + 1, _size + 1);

        /// <summary>
        /// The chunks that are waiting, longest first, so nothing waits more than a frame or two.
        /// Among those queued on the same frame the one nearest to column (x, z) comes first.
        /// </summary>
        public int[] InOrder(double x, double z)
        {
            var chunks = new int[_waiting.Count];
            _waiting.Keys.CopyTo(chunks, 0);
            var order = new (int, double)[chunks.Length];
            for (int k = 0; k < chunks.Length; k++)
            {
                double dx = (chunks[k] % PerSide + 0.5) * _size - x, dz = (chunks[k] / PerSide + 0.5) * _size - z;
                order[k] = (_waiting[chunks[k]], dx * dx + dz * dz);
            }
            Array.Sort(order, chunks);
            return chunks;
        }

        public void Drawn(int chunk) => _waiting.Remove(chunk);

        /// <summary>Frames the oldest one has been waiting for.</summary>
        public int Wait()
        {
            int oldest = Frame;
            foreach (int since in _waiting.Values)
                oldest = Math.Min(oldest, since);
            return Frame - oldest;
        }

        /// <summary>
        /// Chunks that have been queued since the last call with the same since, which starts at 0.
        /// </summary>
        public List<int> Changed(ref long since)
        {
            var chunks = new List<int>();
            for (int c = 0; c < _changed.Length; c++)
                if (_changed[c] > since)
                    chunks.Add(c);
            since = _clock++;
            return chunks;
        }
    }
}
