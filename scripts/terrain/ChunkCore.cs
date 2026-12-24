// Pure C# version of DigTerrain._chunk_surface() (dig_terrain.gd), which
// explains it: the vertices of one chunk of ground and what its soil looks
// like. No Godot types, like SettleCore.cs. Keep the two in step;
// tests/test_chunk_mesh.gd compares them.

namespace DiggerGame
{
    /// <summary>What the soils look like, from Soil (soil.gd), and the grid.</summary>
    public class ChunkLook
    {
        /// <summary>Red, green and blue of each material, one after the other.</summary>
        public float[] Loose = new float[12], Solid = new float[12];
        public float[] Lumps = new float[4];
        public double CoverDepth;
    }

    /// <summary>
    /// The rows of ground a chunk is built from: every step-th one, from one
    /// before the chunk to one after it, each from column X0 on and W wide.
    /// Rows and columns past the edge of the site repeat the outermost one.
    /// </summary>
    public class ChunkRows
    {
        public int X0, W;
        public float[] Height, Loose, LooseMat, LayerMat, Compaction, Orig;
        public byte[] LayerCount, Grass, SandMask;
    }

    /// <summary>The vertices: three, three, four and two numbers each.</summary>
    public class ChunkSurface
    {
        public float[] Verts, Normals, Colors, Texture;
        /// <summary>There is loose soil in it.</summary>
        public bool Spoil;
    }

    public static class ChunkCore
    {
        /// <summary>
        /// Builds the chunk whose first column is (firstX, firstZ), with side
        /// vertices along each side, step columns apart.
        /// </summary>
        public static ChunkSurface Build(SettleParams p, ChunkLook look, ChunkRows rows, int firstX, int firstZ,
            int side, int step)
        {
            int count = side * side + 4 * side;
            var s = new ChunkSurface
            {
                Verts = new float[count * 3], Normals = new float[count * 3],
                Colors = new float[count * 4], Texture = new float[count * 2],
            };
            double half = p.Cells * 0.5, cell = p.CellSize;
            var height = rows.Height;
            var mix = new double[4];
            int k = 0;
            for (int lz = 0; lz < side; lz++)
            {
                int row = (lz + 1) * rows.W - rows.X0;
                int z = firstZ + lz * step;
                for (int lx = 0; lx < side; lx++, k++)
                {
                    int x = firstX + lx * step;
                    int i = row + x;
                    double h = height[i];
                    s.Verts[k * 3] = (float)((x - half) * cell);
                    s.Verts[k * 3 + 1] = (float)h;
                    s.Verts[k * 3 + 2] = (float)((z - half) * cell);
                    double nx = (double)height[row + System.Math.Max(x - step, 0)]
                        - height[row + System.Math.Min(x + step, p.Cells)];
                    double ny = 2.0 * cell * step;
                    double nz = (double)height[i - rows.W] - height[i + rows.W];
                    double length = System.Math.Sqrt(nx * nx + ny * ny + nz * nz);
                    ny /= length;
                    s.Normals[k * 3] = (float)(nx / length);
                    s.Normals[k * 3 + 1] = (float)ny;
                    s.Normals[k * 3 + 2] = (float)(nz / length);
                    if (rows.Grass[i] == 1 && ny > 0.8)
                    {
                        for (int c = 0; c < 3; c++)
                            s.Colors[k * 4 + c] = look.Solid[c];
                        s.Colors[k * 4 + 3] = 1.0f;
                        continue;
                    }
                    Soil(p, look, rows, s, i, k, h, mix);
                }
            }
            // Skirt.
            float drop = (float)(0.3 + step * cell * 2.0);
            for (int edge = 0; edge < 4; edge++)
            {
                for (int e = 0; e < side; e++, k++)
                {
                    int src = edge switch
                    {
                        0 => e,
                        1 => (side - 1) * side + e,
                        2 => e * side,
                        _ => e * side + side - 1,
                    };
                    System.Array.Copy(s.Verts, src * 3, s.Verts, k * 3, 3);
                    s.Verts[k * 3 + 1] -= drop;
                    System.Array.Copy(s.Normals, src * 3, s.Normals, k * 3, 3);
                    System.Array.Copy(s.Colors, src * 4, s.Colors, k * 4, 4);
                    System.Array.Copy(s.Texture, src * 2, s.Texture, k * 2, 2);
                }
            }
            return s;
        }

        /// <summary>
        /// Colour, lumpiness and looseness of column i: the native layer, covered
        /// by whatever loose mix is on top.
        /// </summary>
        private static void Soil(SettleParams p, ChunkLook look, ChunkRows rows, ChunkSurface s, int i, int k, double h,
            double[] mix)
        {
            double loose = rows.Loose[i];
            int native = SettleCore.MaterialAt(p, rows.Orig[i], rows.SandMask[i], h - loose - 0.01);
            double r = look.Solid[native * 3], g = look.Solid[native * 3 + 1], b = look.Solid[native * 3 + 2];
            double lump = look.Lumps[native], free = 0.0;
            if (loose > 1e-4)
            {
                // From the lowest layer that shows up to the one on top.
                int count = rows.LayerCount[i], first = count;
                int at = i * SettleCore.Layers * 4;
                while (first > 0)
                {
                    int q = at + (first - 1) * 4;
                    if ((double)rows.LayerMat[q] + rows.LayerMat[q + 1] + rows.LayerMat[q + 2] + rows.LayerMat[q + 3]
                        >= look.CoverDepth)
                        break;
                    first--;
                }
                double shade = 1.0 - rows.Compaction[i] * 0.18;
                for (int j = first; j <= count; j++)
                {
                    for (int m = 0; m < 4; m++)
                    {
                        mix[m] = j > 0 ? rows.LayerMat[at + (j - 1) * 4 + m] : rows.LooseMat[i * 4 + m];
                        if (j == 0)
                            for (int on = 0; on < count; on++)
                                mix[m] -= rows.LayerMat[at + on * 4 + m];
                    }
                    double lr = 0.0, lg = 0.0, lb = 0.0, total = 0.0, lumps = 0.0;
                    for (int m = 0; m < 4; m++)
                    {
                        double q = mix[m];
                        if (q <= 0.0)
                            continue;
                        lr += look.Loose[m * 3] * q;
                        lg += look.Loose[m * 3 + 1] * q;
                        lb += look.Loose[m * 3 + 2] * q;
                        total += q;
                        lumps += look.Lumps[m] * q;
                    }
                    double share = 1.0 / System.Math.Max(total, 1e-9);
                    double over = System.Math.Clamp(total / look.CoverDepth, 0.0, 1.0);
                    r += (lr * share * shade - r) * over;
                    g += (lg * share * shade - g) * over;
                    b += (lb * share * shade - b) * over;
                    lump += (lumps * share - lump) * over;
                }
                free = System.Math.Clamp(loose / 0.06, 0.0, 1.0) * (1.0 - rows.Compaction[i]);
                s.Spoil = true;
            }
            s.Colors[k * 4] = (float)r;
            s.Colors[k * 4 + 1] = (float)g;
            s.Colors[k * 4 + 2] = (float)b;
            s.Colors[k * 4 + 3] = 0.0f;
            s.Texture[k * 2] = (float)lump;
            s.Texture[k * 2 + 1] = (float)free;
        }

        /// <summary>
        /// The first count numbers of from (0 to 1) as bytes, for a texture.
        /// </summary>
        public static byte[] Bytes(float[] from, int count)
        {
            var to = new byte[count];
            for (int k = 0; k < count; k++)
                to[k] = (byte)System.Math.Clamp(from[k] * 255.0, 0.0, 255.0);
            return to;
        }
    }
}
