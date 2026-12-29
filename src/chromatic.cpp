#include "pipeline.h"

#include <nlohmann/json.hpp>

#include <cmath>
#include <fstream>
#include <stdexcept>

// Lateral chromatic aberration: the lens images red and blue at slightly another
// size than green. Where green sees a point at p, colour c sees it at p + d(p):
//
//     d(p) = (k0 + k1 r² + k2 r⁴) q + t,   q = p from the image centre, r = |q| ≤ reach
//
// with lengths in half diagonals and d in sites. t is a decentred element's share.
// Beyond the farthest measured radius the radial part keeps its size.
//
// A colour channel sees a range of wavelengths, each displaced a little differently,
// so its image is also smeared along the radius, blue's the most. The smear is
// measured as the mean of green's light around a point that gives the colour's.
namespace rawfuse {
namespace {

constexpr int tileSize = 128, blurRadius = 4, searchReach = 4;  // Sites
constexpr double blurSigma = 1.2;
constexpr double blurShare = 0.22;      // Variance left by the blur, for a colour at every fourth site
constexpr double blurArea = 18;         // 4πσ²: sites that share one independent blurred value
constexpr double noisiest = 0.01;       // Relative variance of a blurred value that is used
constexpr double largestShift = 3.5, tileError = 0.12, tileMatch = 0.9;
constexpr double modelError = 0.05;     // Of a tile, beyond its own noise
constexpr size_t minimumTiles = 60, minimumValid = tileSize * tileSize / 8;
constexpr double smallest = 0.04;       // Median displacement worth correcting
constexpr double largestUncertainty = 0.06;
constexpr double largestLeftover = 0.7; // Of the tiles' displacement, not explained by the curve
constexpr double guideSnr2 = 64;        // 8 σ, as for steep edges
constexpr double beyond = 1.5;          // How far a value may lie outside those around it
constexpr double twoLenses = 1.8;       // Aspect ratio from which an image can hold two lenses
constexpr int hueCell = 32;             // Sites
constexpr double besideBright = 3;      // Sites this much darker than their surroundings show the smear
constexpr size_t smearSamples = 80000, minimumSmear = 5000;
constexpr double smearGain = 0.9;       // Misfit it must leave at most, of that without it

struct Sites {
    const std::vector<Site>& all;
    const Layout& layout;
    size_t planes;
    Sites(const std::vector<Site>& s, const Layout& l) : all(s), layout(l), planes(s.size() / l.size()) {}
    size_t index(int y, int x, int c) const { return layout.index(y, x) * planes + (planes == 3 ? size_t(c) : 0); }
    bool has(int y, int x, int c) const { return planes == 3 || layout.colour(y, x) == c; }
};

bool valued(const Site& s) { return !(s.flags & uncovered) && (s.flags & (missing | filled)) != missing; }

template<size_t N>
bool solveSystem(std::array<std::array<double, N + 1>, N> m, std::array<double, N>& x) {
    for (size_t i = 0; i < N; ++i) {
        size_t pivot = i;
        for (size_t r = i + 1; r < N; ++r) if (std::abs(m[r][i]) > std::abs(m[pivot][i])) pivot = r;
        std::swap(m[i], m[pivot]);
        if (!(std::abs(m[i][i]) > 1e-12)) return false;
        for (size_t r = 0; r < N; ++r) {
            if (r == i) continue;
            const double f = m[r][i] / m[i][i];
            for (size_t k = i; k <= N; ++k) m[r][k] -= f * m[i][k];
        }
    }
    for (size_t i = 0; i < N; ++i) x[i] = m[i][N] / m[i][i];
    return true;
}

// Each colour's ln signal around a tile, blurred alike so that colours compare.
struct TileView {
    static constexpr int size = tileSize + 2 * searchReach;
    std::array<std::vector<float>, 3> level, noise;  // ln signal (NaN: unusable), its variance

    TileView(const Sites& sites, int top, int left) {
        constexpr int wide = size + 2 * blurRadius, width = 2 * blurRadius + 1;
        std::array<float, size_t(width)> kernel;
        for (int i = 0; i < width; ++i)
            kernel[size_t(i)] = float(std::exp(-0.5 * (i - blurRadius) * (i - blurRadius) / (blurSigma * blurSigma)));
        // Weight, signal and variance; `bad` counts sites without a clean value.
        std::array<std::vector<float>, 4> in, half;
        for (int c = 0; c < 3; ++c) {
            for (auto& plane : in) plane.assign(size_t(wide) * wide, 0);
            for (auto& plane : half) plane.assign(size_t(size) * wide, 0);
            for (int y = 0; y < wide; ++y)
                for (int x = 0; x < wide; ++x) {
                    const int row = top + y - searchReach - blurRadius, col = left + x - searchReach - blurRadius;
                    if (row < 0 || col < 0 || row >= sites.layout.height || col >= sites.layout.width) {
                        in[3][size_t(y) * wide + x] = 1;
                        continue;
                    }
                    if (!sites.has(row, col, c)) continue;
                    const auto& s = sites.all[sites.index(row, col, c)];
                    const size_t i = size_t(y) * wide + x;
                    if (!valued(s) || (s.flags & (lowerBound | filled))) in[3][i] = 1;
                    else {
                        in[0][i] = 1;
                        in[1][i] = s.signal;
                        in[2][i] = s.variance;
                    }
                }
            for (size_t p = 0; p < 4; ++p)
                for (int y = 0; y < size; ++y)
                    for (int k = 0; k < width; ++k)
                        for (int x = 0; x < wide; ++x)
                            half[p][size_t(y) * wide + x] += kernel[size_t(k)] * in[p][size_t(y + k) * wide + x];
            level[size_t(c)].assign(size_t(size) * size, NAN);
            noise[size_t(c)].assign(size_t(size) * size, 0);
            for (int y = 0; y < size; ++y)
                for (int x = 0; x < size; ++x) {
                    std::array<float, 4> sum{};
                    for (size_t p = 0; p < 4; ++p)
                        for (int k = 0; k < width; ++k) sum[p] += kernel[size_t(k)] * half[p][size_t(y) * wide + x + k];
                    if (sum[3] > 0.01f || !(sum[1] > 0)) continue;
                    const double relative = blurShare * sum[2] * sum[0] / (double(sum[1]) * sum[1]);
                    if (!(relative < noisiest)) continue;
                    level[size_t(c)][size_t(y) * size + x] = std::log(sum[1] / sum[0]);
                    noise[size_t(c)][size_t(y) * size + x] = float(relative);
                }
        }
    }
};

struct Tile {
    double row = 0, col = 0;
    std::array<double, 2> shift{};
    double error = 0;
};

// The shift d for which ln c(p + d) = a + b ln green(p) over the tile. The gain b
// allows for objects whose contrast differs between the colours.
std::optional<Tile> measureTile(const TileView& view, int colour) {
    constexpr int size = TileView::size;
    const auto &target = view.level[size_t(colour)], &green = view.level[1];
    const auto &targetNoise = view.noise[size_t(colour)], &greenNoise = view.noise[1];
    std::array<double, 2> d{};
    double spread = 0.1;
    std::array<double, 4> x{};
    std::vector<double> residuals;
    for (int pass = 0; pass < 20; ++pass) {
        const int oy = int(std::floor(d[0])), ox = int(std::floor(d[1]));
        const double fy = d[0] - oy, fx = d[1] - ox;
        const std::array<double, 4> f{(1 - fy) * (1 - fx), (1 - fy) * fx, fy * (1 - fx), fy * fx};
        struct Row { double value, dy, dx, green, noise; };
        std::vector<Row> rows;
        rows.reserve(tileSize * tileSize);
        double mean = 0;
        for (int y = searchReach; y < size - searchReach; ++y)
            for (int x = searchReach; x < size - searchReach; ++x) {
                const size_t i = size_t(y) * size + x;
                const int ty = y + oy, tx = x + ox;
                if (ty < 1 || tx < 1 || ty + 2 >= size || tx + 2 >= size) continue;
                const auto at = [&](int a, int b) {
                    const size_t j = size_t(ty + a) * size + size_t(tx + b);
                    return f[0] * target[j] + f[1] * target[j + 1] + f[2] * target[j + size] + f[3] * target[j + size + 1];
                };
                const Row row{at(0, 0), (at(1, 0) - at(-1, 0)) / 2, (at(0, 1) - at(0, -1)) / 2, green[i],
                              double(targetNoise[size_t(ty) * size + tx]) + greenNoise[i]};
                if (!std::isfinite(row.value + row.dy + row.dx + row.green)) continue;
                rows.push_back(row);
                mean += row.green;
            }
        if (rows.size() < minimumValid) return {};
        mean /= double(rows.size());
        std::array<std::array<double, 5>, 4> system{};
        x[2] = x[3] = 0;  // The shift is in d now; gain and level carry over
        // Two rounds of reweighting per shift.
        std::array<double, 4> solution{};
        double match = 0;
        for (int round = 0; round < 2; ++round) {
            system = {};
            double sw = 0, sv = 0, sg = 0, svv = 0, sgg = 0, svg = 0;
            residuals.clear();
            for (const auto& r : rows) {
                const std::array<double, 4> a{r.green - mean, 1, -r.dy, -r.dx};
                double w = 1 / (r.noise + spread * spread);
                if (pass || round) {
                    double e = r.value;
                    for (size_t k = 0; k < 4; ++k) e -= a[k] * x[k];
                    residuals.push_back(std::abs(e));
                    w /= 1 + e * e * w / 4;
                }
                for (size_t k = 0; k < 4; ++k) {
                    for (size_t j = 0; j < 4; ++j) system[k][j] += w * a[k] * a[j];
                    system[k][4] += w * a[k] * r.value;
                }
                sw += w, sv += w * r.value, sg += w * r.green;
                svv += w * r.value * r.value, sgg += w * r.green * r.green, svg += w * r.value * r.green;
            }
            if (!solveSystem<4>(system, solution)) return {};
            x = solution;
            match = (svg - sv * sg / sw) / std::sqrt((svv - sv * sv / sw) * (sgg - sg * sg / sw));
            if (!residuals.empty()) spread = std::max(1e-4, 1.4826 * median(residuals));
        }
        d[0] += std::clamp(x[2], -1.0, 1.0);
        d[1] += std::clamp(x[3], -1.0, 1.0);
        if (!(std::hypot(d[0], d[1]) < largestShift)) return {};
        if (std::hypot(x[2], x[3]) > 0.005) continue;
        // The shift's covariance is the inverse of the system, for as many
        // independent values as the blur leaves.
        double variance = 0;
        for (size_t k = 2; k < 4; ++k) {
            auto unit = system;
            for (size_t r = 0; r < 4; ++r) unit[r][4] = r == k;
            std::array<double, 4> column{};
            if (!solveSystem<4>(unit, column)) return {};
            variance += column[k];
        }
        Tile tile;
        tile.shift = d;
        tile.error = std::sqrt(variance * blurArea);
        if (!(tile.error < tileError) || !(match > tileMatch)) return {};
        return tile;
    }
    return {};
}

// Robust weighted fit of the curve to tiles `first`, `first + step`...
bool fitCurve(const std::vector<Tile>& tiles, const Lens& lens, size_t first, size_t step, LateralCurve& curve) {
    std::vector<double> robust(tiles.size(), 1), misfit(tiles.size());
    for (int round = 0; round < 25; ++round) {
        std::array<std::array<double, 6>, 5> system{};
        for (size_t i = first; i < tiles.size(); i += step) {
            const auto& t = tiles[i];
            const auto q = lens.position(t.row, t.col);
            const double r2 = q[0] * q[0] + q[1] * q[1];
            const double w = robust[i] / (t.error * t.error + modelError * modelError);
            for (size_t axis = 0; axis < 2; ++axis) {
                const std::array<double, 5> a{q[axis], q[axis] * r2, q[axis] * r2 * r2, double(axis == 0), double(axis == 1)};
                for (size_t k = 0; k < 5; ++k) {
                    for (size_t j = 0; j < 5; ++j) system[k][j] += w * a[k] * a[j];
                    system[k][5] += w * a[k] * t.shift[axis];
                }
            }
        }
        std::array<double, 5> x{};
        if (!solveSystem<5>(system, x)) return false;
        curve.radial = {x[0], x[1], x[2]};
        curve.offset = {x[3], x[4]};
        std::vector<double> scale;
        for (size_t i = first; i < tiles.size(); i += step) {
            const auto d = curve.at(lens.position(tiles[i].row, tiles[i].col));
            misfit[i] = std::hypot(tiles[i].shift[0] - d[0], tiles[i].shift[1] - d[1]) / std::hypot(tiles[i].error, modelError);
            scale.push_back(misfit[i]);
        }
        const double typical = std::max(1e-3, median(scale));
        for (size_t i = first; i < tiles.size(); i += step) robust[i] = 1 / (1 + std::pow(misfit[i] / (2 * typical), 2));
    }
    return true;
}

LateralCurve fitColour(const std::vector<Tile>& tiles, const Lens& lens) {
    LateralCurve curve;
    curve.tiles = tiles.size();
    if (tiles.size() < minimumTiles) return curve;
    std::vector<double> radii;
    for (const auto& t : tiles) {
        const auto q = lens.position(t.row, t.col);
        radii.push_back(std::hypot(q[0], q[1]));
    }
    std::nth_element(radii.begin(), radii.end() - long(radii.size() / 50) - 1, radii.end());
    const double reach = radii[radii.size() - radii.size() / 50 - 1];
    std::array<LateralCurve, 2> halves{};
    halves[0].reach = halves[1].reach = curve.reach = reach;
    if (!fitCurve(tiles, lens, 0, 1, curve) || !fitCurve(tiles, lens, 0, 2, halves[0]) ||
        !fitCurve(tiles, lens, 1, 2, halves[1])) return curve;
    std::vector<double> before, after, size;
    double apart = 0;
    for (const auto& t : tiles) {
        const auto q = lens.position(t.row, t.col);
        const auto d = curve.at(q), a = halves[0].at(q), b = halves[1].at(q);
        before.push_back(std::hypot(t.shift[0], t.shift[1]));
        after.push_back(std::hypot(t.shift[0] - d[0], t.shift[1] - d[1]));
        size.push_back(std::hypot(d[0], d[1]));
        apart += std::pow(a[0] - b[0], 2) + std::pow(a[1] - b[1], 2);
    }
    curve.before = median(before);
    curve.after = median(after);
    curve.uncertainty = std::sqrt(apart / double(tiles.size())) / 2;
    curve.applied = median(size) > smallest && curve.uncertainty < largestUncertainty &&
                    curve.after < largestLeftover * curve.before;
    return curve;
}

bool strong(const Site& s) { return valued(s) && s.signal > 0 && double(s.signal) * s.signal >= guideSnr2 * s.variance; }

// Green at every pixel, from green alone.
struct GreenPlane {
    int height, width;
    std::vector<float> level;  // ln; NaN where unusable
    std::vector<float> light;  // Linear, everywhere

    GreenPlane(const Sites& sites, const Options& o)
        : height(sites.layout.height), width(sites.layout.width), level(sites.layout.size(), NAN), light(sites.layout.size()) {
        constexpr int margin = 3;
        const auto& all = sites.all;
        const auto& layout = sites.layout;
        parallelRows(height, o.threads, [&](int y) {
            for (int x = 0; x < width; ++x) {
                const size_t i = layout.index(y, x);
                if (sites.has(y, x, 1)) {
                    const auto& s = all[sites.index(y, x, 1)];
                    light[i] = valued(s) ? s.signal : 0;
                    if (strong(s)) level[i] = std::log(s.signal);
                    continue;
                }
                if (y < margin || x < margin || y + margin >= height || x + margin >= width) continue;
                double sum = 0, weights = 0, lo = INFINITY, hi = -INFINITY, mean = 0;
                bool usable = true;
                for (auto [a, b] : {std::pair{0, 1}, std::pair{1, 0}}) {
                    std::array<double, 4> g{};
                    for (int k = 0; k < 4; ++k) {
                        const auto& s = all[layout.index(y + a * (2 * k - 3), x + b * (2 * k - 3))];
                        if ((k == 1 || k == 2) && valued(s)) mean += s.signal / 4;
                        usable &= strong(s);
                        g[size_t(k)] = usable ? std::log(double(s.signal)) : 0;
                    }
                    const double gradient = std::abs(g[1] - g[2]) + 0.5 * (std::abs(g[1] - g[0]) + std::abs(g[3] - g[2])) + 1e-3;
                    sum += (9 * (g[1] + g[2]) - g[0] - g[3]) / 16 / gradient;
                    weights += 1 / gradient;
                    lo = std::min({lo, g[1], g[2]});
                    hi = std::max({hi, g[1], g[2]});
                }
                light[i] = float(mean);
                if (!usable) continue;
                level[i] = float(std::clamp(sum / weights, lo, hi));
                light[i] = std::exp(level[i]);
            }
        });
    }

    // Catmull-Rom between the levels; NaN beside an unusable one.
    double levelAt(double y, double x) const {
        const int y0 = int(std::floor(y)), x0 = int(std::floor(x));
        if (y0 < 1 || x0 < 1 || y0 + 2 >= height || x0 + 2 >= width) return NAN;
        auto weights = [](double t) {
            return std::array<double, 4>{((2 - t) * t - 1) * t / 2, ((3 * t - 5) * t * t + 2) / 2,
                                         ((4 - 3 * t) * t + 1) * t / 2, (t - 1) * t * t / 2};
        };
        const auto wy = weights(y - y0), wx = weights(x - x0);
        double value = 0;
        for (int a = 0; a < 4; ++a) {
            const float* row = level.data() + size_t(y0 + a - 1) * size_t(width) + x0 - 1;
            value += wy[size_t(a)] * (wx[0] * row[0] + wx[1] * row[1] + wx[2] * row[2] + wx[3] * row[3]);
        }
        return value;
    }
    double lightAt(double y, double x) const {
        if (const double value = levelAt(y, x); std::isfinite(value)) return std::exp(value);
        y = std::clamp(y, 0.0, height - 1.001), x = std::clamp(x, 0.0, width - 1.001);
        const int y0 = int(y), x0 = int(x);
        const double fy = y - y0, fx = x - x0;
        const float* row = light.data() + size_t(y0) * size_t(width) + x0;
        return (1 - fy) * ((1 - fx) * row[0] + fx * row[1]) + fy * ((1 - fx) * row[width] + fx * row[width + 1]);
    }

    // The light behind each share of a smear about (y, x), `q` from the lens's centre.
    // Shares that `wanted` gives as zero are skipped.
    LateralCurve::Shares around(double y, double x, std::array<double, 2> q, const LateralCurve::Shares* wanted = nullptr) const {
        const double r = std::hypot(q[0], q[1]);
        const std::array<double, 2> out = r > 0 ? std::array<double, 2>{q[0] / r, q[1] / r} : std::array<double, 2>{0, 1};
        LateralCurve::Shares result{};
        // Light that lands `t` farther out than it should comes from `t` farther in.
        for (size_t j = 0; j < LateralCurve::along.size(); ++j)
            if (!wanted || (*wanted)[j] > 0)
                result[j] = lightAt(y - LateralCurve::along[j] * out[0], x - LateralCurve::along[j] * out[1]);
        for (size_t j = 0; j < LateralCurve::rings.size(); ++j) {
            const size_t k = LateralCurve::along.size() + j;
            if (wanted && !((*wanted)[k] > 0)) continue;
            const double t = LateralCurve::rings[j];
            for (int n = 0; n < 6; ++n) {
                const double c = std::cos(n * 1.0471975511965976), s = std::sin(n * 1.0471975511965976);
                result[k] += lightAt(y + t * (c * out[0] - s * out[1]), x + t * (c * out[1] + s * out[0])) / 6;
            }
        }
        return result;
    }
};

// The smear of one colour, from sites much darker than what surrounds them: there
// the light that strays from bright neighbours shows. The colour's ratio to green is
// taken from sums over cells about 100 sites wide, which the bright parts decide.
struct Smear {
    // Unknowns: each share at each knot. At the centre there is no outward, so only
    // the point itself and the rings are free there.
    static constexpr size_t shares = LateralCurve::shares, knots = LateralCurve::knots, unknowns = shares * knots;
    static constexpr size_t own = 4, lines = LateralCurve::along.size();
    static_assert(LateralCurve::along[own] == 0);
    struct Sample { LateralCurve::Shares light; double value, scale, part; size_t knot; bool half; };
    using Weights = std::array<double, unknowns>;

    // Fits do not depend on each other, so they run side by side.
    struct Fit { int half; bool sharp; };  // The half of the image it is made on (-1: all), and whether nothing smears
    static constexpr std::array<Fit, 5> fits{{{-1, false}, {0, true}, {0, false}, {1, true}, {1, false}}};

    LateralCurve* curve;
    std::vector<Sample> samples;  // None when the image has too few such sites
    std::array<Weights, fits.size()> fitted;

    Smear(const Sites&, const GreenPlane&, Lens&, int colour, const Options&);
    static double misfit(const Sample&, const Weights&);
    Weights fit(Fit) const;
    void judge();
};

Smear::Smear(const Sites& sites, const GreenPlane& green, Lens& lens, int colour, const Options& o)
    : curve(&lens.curves[size_t(colour)]) {
    auto& curve = *this->curve;
    const auto& layout = sites.layout;
    const int cellRows = (layout.height + hueCell - 1) / hueCell, cellCols = (layout.width + hueCell - 1) / hueCell;
    struct Cell { double colour = 0, green = 0, colours = 0, greens = 0; };
    std::vector<Cell> cells(size_t(cellRows) * size_t(cellCols)), wide(cells.size());
    parallelRows(cellRows, o.threads, [&](int r) {
        for (int y = r * hueCell; y < std::min((r + 1) * hueCell, layout.height); ++y)
            for (int x = 0; x < layout.width; ++x) {
                auto& cell = cells[size_t(r) * size_t(cellCols) + size_t(x / hueCell)];
                for (int c : {1, colour}) {
                    if (!sites.has(y, x, c)) continue;
                    const auto& s = sites.all[sites.index(y, x, c)];
                    if (!valued(s) || (s.flags & (lowerBound | filled))) continue;
                    (c == 1 ? cell.green : cell.colour) += s.signal;
                    (c == 1 ? cell.greens : cell.colours) += 1;
                }
            }
    });
    for (int r = 0; r < cellRows; ++r)
        for (int k = 0; k < cellCols; ++k) {
            auto& sum = wide[size_t(r) * size_t(cellCols) + size_t(k)];
            for (int a = std::max(r - 1, 0); a <= std::min(r + 1, cellRows - 1); ++a)
                for (int b = std::max(k - 1, 0); b <= std::min(k + 1, cellCols - 1); ++b) {
                    const auto& c = cells[size_t(a) * size_t(cellCols) + size_t(b)];
                    sum.colour += c.colour, sum.green += c.green, sum.colours += c.colours, sum.greens += c.greens;
                }
            if (sum.colours > 0) sum.colour /= sum.colours;
            if (sum.greens > 0) sum.green /= sum.greens;
        }

    constexpr int border = 16;
    std::vector<std::vector<Point>> eligible(size_t(layout.height));
    parallelRows(layout.height, o.threads, [&](int y) {
        if (y < lens.top + border || y >= lens.top + lens.height - border) return;
        for (int x = lens.left + border; x < lens.left + lens.width - border; ++x) {
            if (!sites.has(y, x, colour)) continue;
            const auto& s = sites.all[sites.index(y, x, colour)];
            const auto& cell = wide[size_t(y / hueCell) * size_t(cellCols) + size_t(x / hueCell)];
            const auto q = lens.position(y, x);
            if (!strong(s) || (s.flags & (lowerBound | filled)) || !(cell.colour > 0) || std::hypot(q[0], q[1]) > curve.reach ||
                !(cell.green > besideBright * green.light[layout.index(y, x)])) continue;
            eligible[size_t(y)].push_back({y, x});
        }
    });
    std::vector<Point> points;
    for (const auto& row : eligible) points.insert(points.end(), row.begin(), row.end());
    curve.smearSites = std::min(points.size(), smearSamples);
    if (points.size() < minimumSmear) return;

    samples.resize(curve.smearSites);
    const double stride = double(points.size()) / double(samples.size());
    parallelRows(int(samples.size()), o.threads, [&](int n) {
        const auto [y, x] = points[size_t(double(n) * stride)];
        const auto q = lens.position(y, x);
        const auto d = curve.at(q);
        const auto& cell = wide[size_t(y / hueCell) * size_t(cellCols) + size_t(x / hueCell)];
        auto& s = samples[size_t(n)];
        s.light = green.around(y - d[0], x - d[1], q);
        s.value = sites.all[sites.index(y, x, colour)].signal * cell.green / cell.colour;
        s.scale = 1 / (s.value + s.light[own]);
        const double at = std::clamp(std::hypot(q[0], q[1]) / curve.reach, 0.0, 1.0) * double(knots - 1);
        s.knot = std::min(size_t(at), knots - 2);
        s.part = at - double(s.knot);
        s.half = (y / 64 + x / 64) % 2;
    });
}

double Smear::misfit(const Sample& s, const Weights& w) {
    double sum = 0;
    for (size_t j = 0; j < shares; ++j)
        sum += s.light[j] * ((1 - s.part) * w[s.knot * shares + j] + s.part * w[(s.knot + 1) * shares + j]);
    return (sum - s.value) * s.scale;
}

// Nonnegative robust least squares, by coordinate descent on the normal equations.
Smear::Weights Smear::fit(Fit kind) const {
    const auto [half, sharp] = kind;
    std::vector<char> free(unknowns, 0);
    for (size_t k = 0; k < knots; ++k)
        for (size_t j = 0; j < shares; ++j) free[k * shares + j] = j == own || (!sharp && (k > 0 || j >= lines));
    Weights w{};
    for (size_t k = 0; k < knots; ++k) w[k * shares + own] = 1;
    for (int round = 0; round < 8; ++round) {
        std::vector<double> size;
        for (const auto& s : samples) if (half < 0 || s.half == bool(half)) size.push_back(std::abs(misfit(s, w)));
        if (size.empty()) return w;
        const double typical = std::max(1e-6, median(size));
        std::vector<double> normal(unknowns * unknowns, 0), right(unknowns, 0);
        for (const auto& s : samples) {
            if (half >= 0 && s.half != bool(half)) continue;
            const double e = misfit(s, w) / (2 * typical), weight = s.scale * s.scale / (1 + e * e);
            std::array<double, 2 * shares> a;
            for (size_t j = 0; j < shares; ++j) a[j] = (1 - s.part) * s.light[j], a[shares + j] = s.part * s.light[j];
            const size_t base = s.knot * shares;
            for (size_t i = 0; i < 2 * shares; ++i) {
                right[base + i] += weight * a[i] * s.value;
                for (size_t j = 0; j < 2 * shares; ++j) normal[(base + i) * unknowns + base + j] += weight * a[i] * a[j];
            }
        }
        for (int sweep = 0; sweep < 400; ++sweep)
            for (size_t i = 0; i < unknowns; ++i) {
                if (!free[i] || !(normal[i * unknowns + i] > 0)) continue;
                double rest = right[i];
                for (size_t j = 0; j < unknowns; ++j) if (j != i) rest -= normal[i * unknowns + j] * w[j];
                w[i] = std::max(0.0, rest / normal[i * unknowns + i]);
            }
    }
    return w;
}

void Smear::judge() {
    // On the half of the image it was not fitted to.
    std::vector<double> before, after;
    for (size_t n = 1; n < fits.size(); ++n)
        for (const auto& s : samples)
            if (s.half != bool(fits[n].half)) (fits[n].sharp ? before : after).push_back(std::abs(misfit(s, fitted[n])));
    curve->smearBefore = median(before);
    curve->smearAfter = median(after);
    const auto& w = fitted[0];
    curve->smeared = curve->smearAfter < smearGain * curve->smearBefore;
    for (size_t k = 0; k < knots; ++k) {
        double sum = 0;
        for (size_t j = 0; j < shares; ++j) sum += w[k * shares + j];
        if (!(sum > 0)) curve->smeared = false;
        for (size_t j = 0; j < shares; ++j) curve->smear[k][j] = sum > 0 ? w[k * shares + j] / sum : j == own;
    }
}

} // namespace

std::array<double, 2> LateralCurve::at(std::array<double, 2> q) const {
    const double r = std::hypot(q[0], q[1]);
    if (r > reach && r > 0) q = {q[0] * reach / r, q[1] * reach / r};
    const double r2 = q[0] * q[0] + q[1] * q[1], g = radial[0] + r2 * (radial[1] + r2 * radial[2]);
    return {g * q[0] + offset[0], g * q[1] + offset[1]};
}

LateralCurve::Shares LateralCurve::smearAt(double radius) const {
    const double x = std::clamp(radius / reach, 0.0, 1.0) * double(knots - 1);
    const size_t k = std::min(size_t(x), knots - 2);
    Shares result;
    for (size_t j = 0; j < shares; ++j) result[j] = smear[k][j] + (x - double(k)) * (smear[k + 1][j] - smear[k][j]);
    return result;
}

std::array<double, 2> Lens::position(double row, double col) const {
    const double unit = std::hypot(height, width) / 2;
    return {(row - top - (height - 1) / 2.0) / unit, (col - left - (width - 1) / 2.0) / unit};
}

const Lens& LateralFit::lensAt(int row, int col) const {
    for (const auto& lens : lenses)
        if (row < lens.top + lens.height && col < lens.left + lens.width) return lens;
    return lenses.back();
}

std::array<double, 2> LateralFit::at(int colour, int row, int col) const {
    if (colour == 1 || lenses.empty()) return {0, 0};
    const auto& lens = lensAt(row, col);
    const auto& curve = lens.curves[size_t(colour)];
    return curve.applied ? curve.at(lens.position(row, col)) : std::array<double, 2>{0, 0};
}

LateralFit measureLateral(const std::vector<Site>& all, const Layout& layout, const Options& o) {
    const Sites sites(all, layout);
    const int rows = layout.height / tileSize, cols = layout.width / tileSize;
    std::array<std::vector<std::optional<Tile>>, 3> found;
    for (auto& list : found) list.resize(size_t(rows) * size_t(cols));
    parallelRows(rows * cols, o.threads, [&](int k) {
        const int top = (layout.height - rows * tileSize) / 2 + k / cols * tileSize;
        const int left = (layout.width - cols * tileSize) / 2 + k % cols * tileSize;
        const TileView view(sites, top, left);
        for (int c : {0, 2})
            if (auto tile = measureTile(view, c)) {
                tile->row = top + (tileSize - 1) / 2.0;
                tile->col = left + (tileSize - 1) / 2.0;
                found[size_t(c)][size_t(k)] = tile;
            }
    }, 1);
    auto fitLens = [&](Lens lens) {
        for (size_t c : {size_t(0), size_t(2)}) {
            std::vector<Tile> tiles;
            for (const auto& t : found[c])
                if (t && t->row >= lens.top && t->row < lens.top + lens.height && t->col >= lens.left &&
                    t->col < lens.left + lens.width) tiles.push_back(*t);
            lens.curves[c] = fitColour(tiles, lens);
        }
        return lens;
    };
    const int height = layout.height, width = layout.width;
    LateralFit fit;
    fit.lenses.push_back(fitLens({0, 0, height, width, {}}));
    if (std::max(height, width) >= twoLenses * std::min(height, width)) {
        const bool beside = width > height;
        const int h = beside ? height : height / 2, w = beside ? width / 2 : width;
        LateralFit pair;
        pair.lenses.push_back(fitLens({0, 0, h, w, {}}));
        pair.lenses.push_back(fitLens({height - h, width - w, h, w, {}}));
        // How much of its tiles' displacement a fit leaves, over both colours.
        auto leftover = [](const LateralFit& f) {
            double before = 0, after = 0;
            for (const auto& lens : f.lenses)
                for (const auto& c : lens.curves) before += c.before * double(c.tiles), after += c.after * double(c.tiles);
            return before > 0 ? after / before : 1;
        };
        if (pair.applied() && (!fit.applied() || leftover(pair) < leftover(fit))) fit = std::move(pair);
    }
    if (fit.applied()) {
        const GreenPlane green(sites, o);
        std::vector<Smear> smears;
        for (auto& lens : fit.lenses)
            for (int c : {0, 2})
                if (lens.curves[size_t(c)].applied) {
                    smears.emplace_back(sites, green, lens, c, o);
                    if (smears.back().samples.empty()) smears.pop_back();
                }
        constexpr int each = int(Smear::fits.size());
        parallelRows(int(smears.size()) * each, o.threads, [&](int n) {
            auto& smear = smears[size_t(n / each)];
            smear.fitted[size_t(n % each)] = smear.fit(Smear::fits[size_t(n % each)]);
        }, 1);
        for (auto& smear : smears) smear.judge();
    }
    return fit;
}

LateralFit readLateral(const RawFrame& frame, const Options& o) {
    LateralFit fit;
    try {
        std::ifstream file(o.lateral);
        if (!file) throw std::runtime_error("cannot open it");
        auto report = nlohmann::json::parse(file);
        if (report.contains("result")) report = nlohmann::json(report["result"]);  // A project of the Mac app
        if (report.at("model") != frame.model)
            throw std::runtime_error("it is from another camera, " + report.at("model").get<std::string>());
        // Lenses are placed on the sensor. Reports without its size are in sensor order.
        const auto turned = report.find("orientation");
        const auto& size = turned == report.end() ? report : *turned;
        const char* const width = turned == report.end() ? "width" : "sensor_width";
        const char* const height = turned == report.end() ? "height" : "sensor_height";
        if (size.at(width) != frame.layout.width || size.at(height) != frame.layout.height)
            throw std::runtime_error("its image has another size");
        for (const auto& item : report.at("chromatic_aberration").at("lenses")) {
            Lens lens;
            lens.top = item.at("top"), lens.left = item.at("left"), lens.height = item.at("height"), lens.width = item.at("width");
            if (lens.top < 0 || lens.left < 0 || lens.height < 1 || lens.width < 1 ||
                lens.top > frame.layout.height - lens.height || lens.left > frame.layout.width - lens.width)
                throw std::runtime_error("its lenses lie outside the image");
            for (size_t c : {size_t(0), size_t(2)}) {
                const auto& entry = item.at("colours").at(std::string(1, "RGB"[c]));
                auto& curve = lens.curves[c];
                curve.applied = entry.at("applied");
                if (!curve.applied) continue;
                curve.radial = entry.at("radial");
                curve.offset = entry.at("offset");
                curve.reach = entry.at("reach");
                for (double q = 0; q <= 1; q += 0.05) {
                    const auto d = curve.at({q, 0});
                    if (!(curve.reach > 0) || !(std::hypot(d[0], d[1]) < 2 * largestShift))
                        throw std::runtime_error("its curve is out of range");
                }
                curve.smeared = entry.at("smear").at("applied");
                if (!curve.smeared) continue;
                curve.smear = entry.at("smear").at("shares");
                for (const auto& knot : curve.smear) {
                    double sum = 0;
                    for (const double share : knot) sum += share < 0 ? INFINITY : share;
                    if (!(std::abs(sum - 1) < 1e-3)) throw std::runtime_error("its smear is out of range");
                }
            }
            fit.lenses.push_back(lens);
        }
        if (!fit.applied()) throw std::runtime_error("it measured no chromatic aberration");
    } catch (const std::exception& error) {
        throw std::runtime_error("--ca " + o.lateral + ": " + error.what());
    }
    return fit;
}

// Moves red and blue onto green. A site's new value is read at p + d(p), between
// sites two apart, where a straight interpolation would lose detail that green has
// kept. The interpolated quantity is therefore the colour's ratio to the green that
// saw the same point, ln c(s) - ln green(s - d): smooth where the hue is, however
// steep the edge. The value is that ratio times the green at p. In the noise, where
// a log is biased, it is the straight interpolation.
void correctLateral(std::vector<Site>& all, const Layout& layout, const LateralFit& fit, const Options& o,
                    std::vector<uint32_t>& sources) {
    if (!fit.applied()) return;
    const Sites sites(all, layout);
    const int height = layout.height, width = layout.width, pitch = sites.planes == 3 ? 1 : 2;
    const GreenPlane green(sites, o);

    for (int c : {0, 2}) {
        if (std::none_of(fit.lenses.begin(), fit.lenses.end(), [&](const Lens& l) { return l.curves[size_t(c)].applied; })) continue;
        int top = 0, left = 0;
        while (!sites.has(top, left, c)) if (++left == 2) left = 0, ++top;
        const int rows = (height - top + pitch - 1) / pitch, cols = (width - left + pitch - 1) / pitch;
        // ln of the colour's ratio to green, and of what sharp green is to smeared
        // green where the smear applies.
        std::vector<float> ratio(size_t(rows) * size_t(cols), NAN), sharpen(ratio.size(), 0);
        parallelRows(rows, o.threads, [&](int r) {
            for (int k = 0; k < cols; ++k) {
                const int y = top + r * pitch, x = left + k * pitch;
                const auto& s = all[sites.index(y, x, c)];
                if (!strong(s)) continue;
                const auto d = fit.at(c, y, x);
                const size_t i = size_t(r) * size_t(cols) + size_t(k);
                const double level = green.levelAt(y - d[0], x - d[1]);
                ratio[i] = float(std::log(double(s.signal)) - level);
                const auto& lens = fit.lensAt(y, x);
                const auto& curve = lens.curves[size_t(c)];
                if (!curve.smeared || !std::isfinite(level)) continue;
                const auto q = lens.position(y, x);
                const auto shares = curve.smearAt(std::hypot(q[0], q[1]));
                const auto light = green.around(y - d[0], x - d[1], q, &shares);
                double smeared = 0;
                for (size_t j = 0; j < shares.size(); ++j) smeared += shares[j] * light[j];
                if (smeared > 0) sharpen[i] = float(level - std::log(smeared));
            }
        });
        // The smear explains a site only if it leaves the colour's ratio to green
        // smoother than a sharp image would, and than no relation to green would:
        // a colour that does not follow green's edges must not be given them. For the
        // same reason `follows` says how far to use green at all between the sites.
        std::vector<float> trusted(sharpen.size(), 0), follows(sharpen.size(), 1);
        parallelRows(rows, o.threads, [&](int r) {
            if (r < 1 || r + 1 >= rows) return;
            for (int k = 1; k + 1 < cols; ++k) {
                const size_t i = size_t(r) * size_t(cols) + size_t(k);
                std::array<double, 3> lo, hi;
                lo.fill(INFINITY), hi.fill(-INFINITY);
                for (int a = -1; a <= 1; ++a)
                    for (int b = -1; b <= 1; ++b) {
                        const size_t j = size_t(r + a) * size_t(cols) + size_t(k + b);
                        const auto& s = all[sites.index(top + (r + a) * pitch, left + (k + b) * pitch, c)];
                        if (!std::isfinite(ratio[j]) || !(s.signal > 0)) continue;
                        const std::array<double, 3> v{ratio[j] + sharpen[j], ratio[j], std::log(double(s.signal))};
                        for (size_t n = 0; n < 3; ++n) lo[n] = std::min(lo[n], v[n]), hi[n] = std::max(hi[n], v[n]);
                    }
                const double with = hi[0] - lo[0], without = std::min(hi[1] - lo[1], hi[2] - lo[2]);
                const double share = without > 0 ? std::clamp(2 * (1 - with / without), 0.0, 1.0) : 0;
                trusted[i] = float(share * sharpen[i]);
                const double guided = std::max(0.0, (1 - share) * (hi[1] - lo[1]) + share * with), own = hi[2] - lo[2];
                const double g = std::pow(guided + 1e-3, 4), u = std::pow(own + 1e-3, 4);
                follows[i] = float(u / (u + g));
            }
        });
        std::vector<Site> moved(ratio.size());
        std::vector<uint32_t> movedSources(sources.empty() ? 0 : ratio.size());
        parallelRows(rows, o.threads, [&](int r) {
            for (int k = 0; k < cols; ++k) {
                const size_t out = size_t(r) * size_t(cols) + size_t(k);
                const int y = top + r * pitch, x = left + k * pitch;
                const size_t own = sites.index(y, x, c);
                moved[out] = all[own];
                if (!sources.empty()) movedSources[out] = sources[own];
                if (!valued(all[own])) continue;
                const auto d = fit.at(c, y, x);
                const double py = std::clamp(r + d[0] / pitch, 0.0, double(rows - 1)), px = std::clamp(k + d[1] / pitch, 0.0, double(cols - 1));
                const int r0 = std::min(int(py), std::max(rows - 2, 0)), k0 = std::min(int(px), std::max(cols - 2, 0));
                double guide = 0, total = 0, straight = 0, straightVariance = 0, logRatio = 0, relative = 0;
                double lo = INFINITY, hi = -INFINITY;
                Site result = all[own];
                uint32_t source = 0;
                uint16_t flags = 0, frames = 0;
                for (int a = 0; a < 2; ++a)
                    for (int b = 0; b < 2; ++b) {
                        const double w = (a ? py - r0 : 1 - (py - r0)) * (b ? px - k0 : 1 - (px - k0));
                        if (!(w > 0)) continue;
                        const size_t j = sites.index(top + (r0 + a) * pitch, left + (k0 + b) * pitch, c);
                        const auto& s = all[j];
                        if (!valued(s)) continue;
                        total += w;
                        straight += w * s.signal;
                        straightVariance += w * w * s.variance;
                        const size_t i = size_t(r0 + a) * size_t(cols) + size_t(k0 + b);
                        logRatio += w * (ratio[i] + trusted[i]);
                        relative += w * w * s.variance / (double(s.signal) * s.signal);
                        const double sharp = s.signal * std::exp(double(trusted[i]));
                        guide += w * follows[i];
                        lo = std::min({lo, double(s.signal), sharp});
                        hi = std::max({hi, double(s.signal), sharp});
                        flags |= s.flags;
                        frames = std::max(frames, s.frames);
                        if (!sources.empty() && sources[j]) source = !source || source == sources[j] ? sources[j] : mixedSource;
                    }
                if (!(total > 0)) continue;
                result.signal = float(straight / total);
                result.variance = float(straightVariance / (total * total));
                const double guided = std::exp(logRatio / total + green.level[layout.index(y, x)]);
                if (std::isfinite(guided)) {
                    const double g = guide / total, limited = std::clamp(guided, lo / beyond, hi * beyond);
                    const double value = straight > 0 ? std::exp(g * std::log(limited) + (1 - g) * std::log(straight / total)) : limited;
                    result.signal = float(value);
                    result.variance = float(value * value * relative / (total * total));
                }
                result.flags = flags;
                result.frames = frames;
                moved[out] = result;
                if (!sources.empty()) movedSources[out] = source;
            }
        });
        parallelRows(rows, o.threads, [&](int r) {
            for (int k = 0; k < cols; ++k) {
                const size_t out = size_t(r) * size_t(cols) + size_t(k), own = sites.index(top + r * pitch, left + k * pitch, c);
                all[own] = moved[out];
                if (!sources.empty()) sources[own] = movedSources[out];
            }
        });
    }
}

} // namespace rawfuse
