/**
 * Road-plane geometry for the calibration editor, the same maths as
 * backend/groundMap.m. Points are image fractions (0..1), as config.json
 * stores them; road coordinates are metres (U across the road, V along it,
 * 0 at the near-left calibration point). The backend works in pixels, but
 * pixels and fractions differ by a scale and shift, so both give the same
 * road positions.
 */
export type P2 = [number, number];
export type H3 = number[]; // row-major 3x3

/** Solve A x = b (n x n) by Gaussian elimination with partial pivoting; null if singular. */
function solve(A: number[][], b: number[]): number[] | null {
  const n = b.length;
  const M = A.map((row, i) => [...row, b[i]]);
  for (let c = 0; c < n; c++) {
    let p = c;
    for (let r = c + 1; r < n; r++) if (Math.abs(M[r][c]) > Math.abs(M[p][c])) p = r;
    if (Math.abs(M[p][c]) < 1e-12) return null;
    [M[c], M[p]] = [M[p], M[c]];
    for (let r = c + 1; r < n; r++) {
      const f = M[r][c] / M[c][c];
      for (let k = c; k <= n; k++) M[r][k] -= f * M[c][k];
    }
  }
  const x = new Array(n).fill(0);
  for (let r = n - 1; r >= 0; r--) {
    let s = M[r][n];
    for (let k = r + 1; k < n; k++) s -= M[r][k] * x[k];
    x[r] = s / M[r][r];
  }
  return x;
}

/** Homography mapping the 4 src points onto the 4 dst points (h33 = 1), or null. */
export function homography(src: P2[], dst: P2[]): H3 | null {
  const A: number[][] = [];
  const b: number[] = [];
  for (let k = 0; k < 4; k++) {
    const [x, y] = src[k];
    const [u, v] = dst[k];
    A.push([x, y, 1, 0, 0, 0, -x * u, -y * u]); b.push(u);
    A.push([0, 0, 0, x, y, 1, -x * v, -y * v]); b.push(v);
  }
  const h = solve(A, b);
  return h ? [...h, 1] : null;
}

export function invert(H: H3): H3 {
  const [a, b, c, d, e, f, g, h, i] = H;
  const A = e * i - f * h, B = -(d * i - f * g), C = d * h - e * g;
  const det = a * A + b * B + c * C;
  return [A / det, -(b * i - c * h) / det, (b * f - c * e) / det,
    B / det, (a * i - c * g) / det, -(a * f - c * d) / det,
    C / det, -(a * h - b * g) / det, (a * e - b * d) / det];
}

export const det3 = (H: H3) =>
  H[0] * (H[4] * H[8] - H[5] * H[7]) - H[1] * (H[3] * H[8] - H[5] * H[6]) + H[2] * (H[3] * H[7] - H[4] * H[6]);

/** Third homogeneous coordinate: its sign tells which side of the horizon a point is on. */
export const wOf = (H: H3, p: P2) => H[6] * p[0] + H[7] * p[1] + H[8];

export function apply(H: H3, p: P2): P2 {
  const w = wOf(H, p);
  return [(H[0] * p[0] + H[1] * p[1] + H[2]) / w, (H[3] * p[0] + H[4] * p[1] + H[5]) / w];
}

export function pointInPolygon(p: P2, poly: P2[]): boolean {
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, yi] = poly[i], [xj, yj] = poly[j];
    if ((yi > p[1]) !== (yj > p[1]) && p[0] < ((xj - xi) * (p[1] - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

/** The same rules as loadConfig.m's calibrationProblem; '' when the 4 points are usable. */
export function calibrationProblem(pts: P2[]): string {
  if (pts.length !== 4) return "Place all 4 points.";
  let area = 0;
  for (let i = 0; i < 4; i++) { const [x1, y1] = pts[i], [x2, y2] = pts[(i + 1) % 4]; area += x1 * y2 - x2 * y1; }
  if (Math.abs(area) / 2 <= 1e-6) return "The 4 points have no area.";
  const z = pts.map((p, i) => {
    const q = pts[(i + 1) % 4], r = pts[(i + 2) % 4];
    return (q[0] - p[0]) * (r[1] - q[1]) - (q[1] - p[1]) * (r[0] - q[0]);
  });
  if (!(z.every((v) => v > 0) || z.every((v) => v < 0)))
    return "The points must go round the rectangle in order (near-left, near-right, far-right, far-left) without crossing.";
  if ((pts[0][1] + pts[1][1]) / 2 <= (pts[2][1] + pts[3][1]) / 2)
    return "Points 1 and 2 are the near edge: they must be lower in the image than 3 and 4.";
  return "";
}

export interface Camera { heightM: number; hfovDeg: number; foot: P2 }

const mul3 = (A: H3, B: H3): H3 => {
  const C = new Array(9).fill(0);
  for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) for (let k = 0; k < 3; k++) C[i * 3 + j] += A[i * 3 + k] * B[k * 3 + j];
  return C;
};

/**
 * The camera behind a calibration, as backend/groundMap.m recovers it
 * (Zhang's method for one plane, square pixels, optical axis through the
 * image centre). H maps image fractions to metres; aspect is the image's
 * width over height. null when no such camera fits.
 */
export function cameraFromHomography(H: H3, aspect: number): Camera | null {
  // image coordinates in units of the image height, origin at the centre
  const toFrac: H3 = [1 / aspect, 0, 0.5, 0, 1, 0.5, 0, 0, 1];
  const g = invert(mul3(H, toFrac));                      // road -> centred image
  const g1 = [g[0], g[3], g[6]], g2 = [g[1], g[4], g[7]], g3 = [g[2], g[5], g[8]];
  const a1 = g1[0] * g2[0] + g1[1] * g2[1], b1 = -g1[2] * g2[2];
  const a2 = g1[0] ** 2 + g1[1] ** 2 - g2[0] ** 2 - g2[1] ** 2, b2 = -(g1[2] ** 2 - g2[2] ** 2);
  const x = (a1 * b1 + a2 * b2) / (a1 * a1 + a2 * a2);   // 1/f^2, least squares
  if (!(x > 0) || !Number.isFinite(x)) return null;
  const f = 1 / Math.sqrt(x);
  const k = (v: number[]) => [v[0] / f, v[1] / f, v[2]];
  const n = (v: number[]) => Math.hypot(v[0], v[1], v[2]);
  const lam = 1 / n(k(g1));
  let r1 = k(g1).map((v) => v * lam), r2 = k(g2).map((v) => v * lam), t = k(g3).map((v) => v * lam);
  if (t[2] < 0) { r1 = r1.map((v) => -v); r2 = r2.map((v) => -v); t = t.map((v) => -v); }
  const r3 = [r1[1] * r2[2] - r1[2] * r2[1], r1[2] * r2[0] - r1[0] * r2[2], r1[0] * r2[1] - r1[1] * r2[0]];
  const dot = (a: number[], b: number[]) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const C = [-dot(r1, t), -dot(r2, t), -dot(r3, t)];
  const heightM = Math.abs(C[2]);
  const hfovDeg = (2 * Math.atan(aspect / 2 / f) * 180) / Math.PI;
  const ok = C.every(Number.isFinite) && Math.abs(n(r2) - 1) < 0.25 && heightM >= 1 && heightM <= 200 && hfovDeg >= 5 && hfovDeg <= 150;
  return ok ? { heightM, hfovDeg, foot: [C[0], C[1]] } : null;
}

export interface RoadGeometry {
  H: H3;               // image fraction -> road metres
  Hinv: H3;            // road metres -> image fraction
  side: number;        // sign of w for points on the road
  uMin: number; uMax: number;
  vMin: number; vMax: number;    // after the distance limit
  vFar: number;        // farthest road point of the road area without the limit
  areaM2: number;      // road area of the road area polygon (within the limit)
  aboveHorizon: boolean; // part of the road area is on or above the horizon
  camera: Camera | null;
}

/**
 * Road extent and area of the road-area polygon under a calibration, by
 * sampling the polygon on a grid of image fractions (the backend counts
 * pixels the same way). null when the calibration is unusable.
 */
export function roadGeometry(calib: P2[], widthM: number, lengthM: number, maxDistM: number, roi: P2[], aspect = 16 / 9, samples = 160): RoadGeometry | null {
  if (calibrationProblem(calib) || !(widthM > 0) || !(lengthM > 0) || roi.length < 3) return null;
  const H = homography(calib, [[0, 0], [widthM, 0], [widthM, lengthM], [0, lengthM]]);
  if (!H) return null;
  const side = Math.sign(wOf(H, calib[0]));
  const dA = Math.abs(det3(H));
  const xs = roi.map((p) => p[0]), ys = roi.map((p) => p[1]);
  const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
  const nx = samples, ny = Math.max(8, Math.round(samples * 0.6));
  const sx = (x1 - x0) / nx, sy = (y1 - y0) / ny;
  const pts: { u: number; v: number; a: number }[] = [];
  let above = false;
  for (let j = 0; j < ny; j++) {
    for (let i = 0; i < nx; i++) {
      const p: P2 = [x0 + (i + 0.5) * sx, y0 + (j + 0.5) * sy];
      if (!pointInPolygon(p, roi)) continue;
      const w = wOf(H, p);
      if (Math.sign(w) !== side || Math.abs(w) < 1e-12) { above = true; continue; }
      const [u, v] = apply(H, p);
      pts.push({ u, v, a: (dA / Math.abs(w) ** 3) * sx * sy });
    }
  }
  if (!pts.length) return null;
  let vMin = Infinity, vFar = -Infinity;
  for (const p of pts) { vMin = Math.min(vMin, p.v); vFar = Math.max(vFar, p.v); }
  const limit = maxDistM > 0 ? vMin + maxDistM : Infinity;
  let uMin = Infinity, uMax = -Infinity, vMax = -Infinity, areaM2 = 0;
  for (const p of pts) {
    if (p.v > limit) continue;
    uMin = Math.min(uMin, p.u); uMax = Math.max(uMax, p.u); vMax = Math.max(vMax, p.v);
    areaM2 += p.a;
  }
  return { H, Hinv: invert(H), side, uMin, uMax, vMin, vMax, vFar, areaM2, aboveHorizon: above, camera: cameraFromHomography(H, aspect) };
}

/** Image segment of the road line from a to b (metres), or null if it is not in front of the camera. */
export function roadSegment(g: RoadGeometry, a: P2, b: P2): [P2, P2] | null {
  const pa = apply(g.Hinv, a), pb = apply(g.Hinv, b);
  // a road point maps to an image point whose forward w has the road's sign
  if (Math.sign(wOf(g.H, pa)) !== g.side || Math.sign(wOf(g.H, pb)) !== g.side) return null;
  if (![...pa, ...pb].every(Number.isFinite)) return null;
  return [pa, pb];
}
