// Delaunay triangulation and linear interpolation over it, for the signal
// map. A port of Delaunator (Mapbox, ISC licence, v4 predicates) followed by
// the linear interpolant matplotlib's LinearTriInterpolator gives, which is
// what python/analysis.py build_grid uses (MATLAB griddata 'linear').
//
// For points in general position the Delaunay triangulation is unique, so
// this and the Python's qhull triangulation agree and so do the
// interpolated values. Where four or more points lie on one circle (a
// perfectly regular grid of positions) the triangulation is not unique and
// the two may interpolate differently between them.
//
// Delaunator's licence, which covers the triangulation below:
//
// ISC License
//
// Copyright (c) 2021, Mapbox
//
// Permission to use, copy, modify, and/or distribute this software for any
// purpose with or without fee is hereby granted, provided that the above
// copyright notice and this permission notice appear in all copies.
//
// THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
// WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
// MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
// ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
// WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
// ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
// OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
import 'dart:math' as math;
import 'dart:typed_data';

class Delaunay {
  /// Triangulates the points ([coords] is x0, y0, x1, y1, ...).
  /// [triangles] holds three point indices a triangle; it is empty when
  /// every point is on one line.
  factory Delaunay(Float64List coords) {
    final d = Delaunay._(coords);
    d._update();
    return d;
  }

  Delaunay._(this.coords) : _n = coords.length >> 1 {
    final maxTriangles = math.max(2 * _n - 5, 0);
    _triangles = Int32List(maxTriangles * 3);
    _halfedges = Int32List(maxTriangles * 3);
    _hashSize = math.sqrt(_n).ceil();
    _hullPrev = Int32List(_n);
    _hullNext = Int32List(_n);
    _hullTri = Int32List(_n);
    _hullHash = Int32List(math.max(_hashSize, 1));
    _ids = Int32List(_n);
    _dists = Float64List(_n);
  }

  final Float64List coords;
  final int _n;
  late Int32List _triangles;
  late Int32List _halfedges;
  late int _hashSize;
  late Int32List _hullPrev, _hullNext, _hullTri, _hullHash;
  late Int32List _ids;
  late Float64List _dists;
  int _trianglesLen = 0;
  int _hullStart = 0;
  double _cx = 0, _cy = 0;
  final _edgeStack = Int32List(512);

  /// Three point indices a triangle.
  Int32List get triangles => Int32List.sublistView(_triangles, 0, _trianglesLen);

  static const _eps = 2.220446049250313e-16; // 2^-52

  void _update() {
    final n = _n;
    if (n < 3) return;
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < n; i++) {
      final x = coords[2 * i], y = coords[2 * i + 1];
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
      _ids[i] = i;
    }
    final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;

    var minDist = double.infinity;
    var i0 = 0, i1 = 0, i2 = 0;
    for (var i = 0; i < n; i++) {
      final d = _dist(cx, cy, coords[2 * i], coords[2 * i + 1]);
      if (d < minDist) {
        i0 = i;
        minDist = d;
      }
    }
    final i0x = coords[2 * i0], i0y = coords[2 * i0 + 1];
    minDist = double.infinity;
    for (var i = 0; i < n; i++) {
      if (i == i0) continue;
      final d = _dist(i0x, i0y, coords[2 * i], coords[2 * i + 1]);
      if (d < minDist && d > 0) {
        i1 = i;
        minDist = d;
      }
    }
    var i1x = coords[2 * i1], i1y = coords[2 * i1 + 1];
    var minRadius = double.infinity;
    for (var i = 0; i < n; i++) {
      if (i == i0 || i == i1) continue;
      final r = _circumradius(
          i0x, i0y, i1x, i1y, coords[2 * i], coords[2 * i + 1]);
      if (r < minRadius) {
        i2 = i;
        minRadius = r;
      }
    }
    var i2x = coords[2 * i2], i2y = coords[2 * i2 + 1];
    if (minRadius == double.infinity) return; // all on one line

    if (_orient(i0x, i0y, i1x, i1y, i2x, i2y)) {
      final i = i1;
      final x = i1x, y = i1y;
      i1 = i2;
      i1x = i2x;
      i1y = i2y;
      i2 = i;
      i2x = x;
      i2y = y;
    }
    final center = _circumcenter(i0x, i0y, i1x, i1y, i2x, i2y);
    _cx = center.$1;
    _cy = center.$2;
    for (var i = 0; i < n; i++) {
      _dists[i] = _dist(coords[2 * i], coords[2 * i + 1], _cx, _cy);
    }
    // Sort the ids by distance from the seed circumcentre.
    final order = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        final c = _dists[a].compareTo(_dists[b]);
        return c != 0 ? c : a.compareTo(b);
      });
    for (var i = 0; i < n; i++) {
      _ids[i] = order[i];
    }

    _hullStart = i0;
    _hullNext[i0] = _hullPrev[i2] = i1;
    _hullNext[i1] = _hullPrev[i0] = i2;
    _hullNext[i2] = _hullPrev[i1] = i0;
    _hullTri[i0] = 0;
    _hullTri[i1] = 1;
    _hullTri[i2] = 2;
    _hullHash.fillRange(0, _hullHash.length, -1);
    _hullHash[_hashKey(i0x, i0y)] = i0;
    _hullHash[_hashKey(i1x, i1y)] = i1;
    _hullHash[_hashKey(i2x, i2y)] = i2;

    _trianglesLen = 0;
    _addTriangle(i0, i1, i2, -1, -1, -1);

    var xp = 0.0, yp = 0.0;
    for (var k = 0; k < n; k++) {
      final i = _ids[k];
      final x = coords[2 * i], y = coords[2 * i + 1];
      // Skip near-duplicate points.
      if (k > 0 && (x - xp).abs() <= _eps && (y - yp).abs() <= _eps) continue;
      xp = x;
      yp = y;
      if (i == i0 || i == i1 || i == i2) continue;

      // A visible edge on the convex hull, found through the hash.
      var start = 0;
      final key = _hashKey(x, y);
      for (var j = 0; j < _hashSize; j++) {
        start = _hullHash[(key + j) % _hashSize];
        if (start != -1 && start != _hullNext[start]) break;
      }
      start = _hullPrev[start];
      var e = start;
      int q;
      while (true) {
        q = _hullNext[e];
        if (_orient(x, y, coords[2 * e], coords[2 * e + 1], coords[2 * q],
            coords[2 * q + 1])) {
          break;
        }
        e = q;
        if (e == start) {
          e = -1;
          break;
        }
      }
      if (e == -1) continue; // a near-duplicate

      var t = _addTriangle(e, i, _hullNext[e], -1, -1, _hullTri[e]);
      _hullTri[i] = _legalize(t + 2);
      _hullTri[e] = t;

      var nn = _hullNext[e];
      while (true) {
        q = _hullNext[nn];
        if (!_orient(x, y, coords[2 * nn], coords[2 * nn + 1], coords[2 * q],
            coords[2 * q + 1])) {
          break;
        }
        t = _addTriangle(nn, i, q, _hullTri[i], -1, _hullTri[nn]);
        _hullTri[i] = _legalize(t + 2);
        _hullNext[nn] = nn; // removed from the hull
        nn = q;
      }
      if (e == start) {
        while (true) {
          q = _hullPrev[e];
          if (!_orient(x, y, coords[2 * q], coords[2 * q + 1], coords[2 * e],
              coords[2 * e + 1])) {
            break;
          }
          t = _addTriangle(q, i, e, -1, _hullTri[e], _hullTri[q]);
          _legalize(t + 2);
          _hullTri[q] = t;
          _hullNext[e] = e;
          e = q;
        }
      }
      _hullStart = _hullPrev[i] = e;
      _hullNext[e] = _hullPrev[nn] = i;
      _hullNext[i] = nn;
      _hullHash[_hashKey(x, y)] = i;
      _hullHash[_hashKey(coords[2 * e], coords[2 * e + 1])] = e;
    }
  }

  int _hashKey(double x, double y) =>
      (_pseudoAngle(x - _cx, y - _cy) * _hashSize).floor() % _hashSize;

  int _legalize(int a) {
    var i = 0;
    var ar = 0;
    while (true) {
      final b = _halfedges[a];
      final a0 = a - a % 3;
      ar = a0 + (a + 2) % 3;
      if (b == -1) {
        if (i == 0) break;
        a = _edgeStack[--i];
        continue;
      }
      final b0 = b - b % 3;
      final al = a0 + (a + 1) % 3;
      final bl = b0 + (b + 2) % 3;
      final p0 = _triangles[ar];
      final pr = _triangles[a];
      final pl = _triangles[al];
      final p1 = _triangles[bl];
      final illegal = _inCircle(
          coords[2 * p0], coords[2 * p0 + 1],
          coords[2 * pr], coords[2 * pr + 1],
          coords[2 * pl], coords[2 * pl + 1],
          coords[2 * p1], coords[2 * p1 + 1]);
      if (illegal) {
        _triangles[a] = p1;
        _triangles[b] = p0;
        final hbl = _halfedges[bl];
        if (hbl == -1) {
          var e = _hullStart;
          do {
            if (_hullTri[e] == bl) {
              _hullTri[e] = a;
              break;
            }
            e = _hullPrev[e];
          } while (e != _hullStart);
        }
        _link(a, hbl);
        _link(b, _halfedges[ar]);
        _link(ar, bl);
        final br = b0 + (b + 1) % 3;
        if (i < _edgeStack.length) _edgeStack[i++] = br;
      } else {
        if (i == 0) break;
        a = _edgeStack[--i];
      }
    }
    return ar;
  }

  void _link(int a, int b) {
    _halfedges[a] = b;
    if (b != -1) _halfedges[b] = a;
  }

  int _addTriangle(int i0, int i1, int i2, int a, int b, int c) {
    final t = _trianglesLen;
    _triangles[t] = i0;
    _triangles[t + 1] = i1;
    _triangles[t + 2] = i2;
    _link(t, a);
    _link(t + 1, b);
    _link(t + 2, c);
    _trianglesLen += 3;
    return t;
  }

  static double _pseudoAngle(double dx, double dy) {
    final p = dx / (dx.abs() + dy.abs());
    return (dy > 0 ? 3 - p : 1 + p) / 4;
  }

  static double _dist(double ax, double ay, double bx, double by) {
    final dx = ax - bx, dy = ay - by;
    return dx * dx + dy * dy;
  }

  static bool _orient(
      double px, double py, double qx, double qy, double rx, double ry) {
    return (qy - py) * (rx - qx) - (qx - px) * (ry - qy) < 0;
  }

  static bool _inCircle(double ax, double ay, double bx, double by, double cx,
      double cy, double px, double py) {
    final dx = ax - px, dy = ay - py;
    final ex = bx - px, ey = by - py;
    final fx = cx - px, fy = cy - py;
    final ap = dx * dx + dy * dy;
    final bp = ex * ex + ey * ey;
    final cp = fx * fx + fy * fy;
    return dx * (ey * cp - bp * fy) -
            dy * (ex * cp - bp * fx) +
            ap * (ex * fy - ey * fx) <
        0;
  }

  static double _circumradius(
      double ax, double ay, double bx, double by, double cx, double cy) {
    final dx = bx - ax, dy = by - ay;
    final ex = cx - ax, ey = cy - ay;
    final bl = dx * dx + dy * dy;
    final cl = ex * ex + ey * ey;
    final d = 0.5 / (dx * ey - dy * ex);
    final x = (ey * bl - dy * cl) * d;
    final y = (dx * cl - ex * bl) * d;
    final r = x * x + y * y;
    return r.isFinite ? r : double.infinity;
  }

  static (double, double) _circumcenter(
      double ax, double ay, double bx, double by, double cx, double cy) {
    final dx = bx - ax, dy = by - ay;
    final ex = cx - ax, ey = cy - ay;
    final bl = dx * dx + dy * dy;
    final cl = ex * ex + ey * ey;
    final d = 0.5 / (dx * ey - dy * ex);
    return (ax + (ey * bl - dy * cl) * d, ay + (dx * cl - ex * bl) * d);
  }
}

/// Linear interpolation of [values] at the points of [coords], onto the
/// grid x = [xs], y = [ys] (row-major, rows along y). NaN outside the
/// convex hull. Null when the points cannot be triangulated (fewer than
/// three, or all on one line).
Float64List? interpolateLinear(
    Float64List coords, Float64List values, Float64List xs, Float64List ys) {
  final tri = Delaunay(coords).triangles;
  if (tri.isEmpty) return null;
  final nx = xs.length, ny = ys.length;
  final out = Float64List(nx * ny)..fillRange(0, nx * ny, double.nan);
  if (nx == 0 || ny == 0) return out;
  final x0 = xs[0], y0 = ys[0];
  final dxg = nx > 1 ? xs[1] - xs[0] : 1.0;
  final dyg = ny > 1 ? ys[1] - ys[0] : 1.0;
  for (var t = 0; t < tri.length; t += 3) {
    final a = tri[t], b = tri[t + 1], c = tri[t + 2];
    final ax = coords[2 * a], ay = coords[2 * a + 1];
    final bx = coords[2 * b], by = coords[2 * b + 1];
    final cx = coords[2 * c], cy = coords[2 * c + 1];
    final det = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    if (det == 0) continue;
    final za = values[a], zb = values[b], zc = values[c];
    // The cells whose nodes this triangle can hold.
    final lo = math.min(ax, math.min(bx, cx)), hi = math.max(ax, math.max(bx, cx));
    final bo = math.min(ay, math.min(by, cy)), to = math.max(ay, math.max(by, cy));
    final c0 = math.max(0, ((lo - x0) / dxg).floor());
    final c1 = math.min(nx - 1, ((hi - x0) / dxg).ceil());
    final r0 = math.max(0, ((bo - y0) / dyg).floor());
    final r1 = math.min(ny - 1, ((to - y0) / dyg).ceil());
    // Barycentric weights; a node exactly on an edge belongs to both
    // triangles and gets the same value from either.
    const tol = -1e-12;
    for (var r = r0; r <= r1; r++) {
      final y = ys[r];
      for (var col = c0; col <= c1; col++) {
        final x = xs[col];
        final l1 = ((by - cy) * (x - cx) + (cx - bx) * (y - cy)) / det;
        if (l1 < tol) continue;
        final l2 = ((cy - ay) * (x - cx) + (ax - cx) * (y - cy)) / det;
        if (l2 < tol) continue;
        final l3 = 1 - l1 - l2;
        if (l3 < tol) continue;
        final k = r * nx + col;
        if (out[k].isNaN) out[k] = l1 * za + l2 * zb + l3 * zc;
      }
    }
  }
  return out;
}
