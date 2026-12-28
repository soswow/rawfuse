#include "pipeline.h"

#include <nlohmann/json.hpp>

#include <cmath>
#include <fstream>
#include <map>

// How far the sensor is from linear, measured from the bracket.
//
// Two frames of one scene see every site at the same ratio of light. If their
// readings' ratio changes with the level, the sensor is not linear: with h the
// error in ln, ln(x_b / x_a) = ln r + h(x_b) - h(x_a). Medians of the ratio per
// step, colour and level give h as a curve over half-stop nodes.
//
// A power law, h = k ln x, only changes the ratio by a constant, which cannot be
// told from the exposures. Green is therefore taken as linear on average over the
// lower levels. Red and blue share green's exposure ratio, which fixes their power
// law against green's; their level is a matter of white balance and is left alone.
namespace rawfuse {
namespace {

constexpr int nodes = Response::nodes, unknowns = 3 * nodes;
constexpr double lowest = 0.012;            // Readings used, as a fraction of the range
constexpr double linearBelow = 0.26;        // Where green is linear on average
constexpr double binWidth = 0.15;           // ln
constexpr size_t minimumBin = 200, minimumSteps = 3, minimumPoints = 40;
constexpr double noisiest = 0.06;           // ln spread of a bin; more biases the level it is put at
constexpr double pointError = 0.0015;       // Scene and glare, beyond the bin's own noise
constexpr double colourError = 0.003;       // Of one step's ratio between colours (flickering light)
constexpr double roughness = 0.004;         // Expected second difference of the nodes
// Rows of a frame whose exposures differ by more than the first are left out, or
// by more than the second when too few frames remain.
constexpr std::array<double, 2> unevenShutter{0.03, 0.2};
constexpr double brightEnough = 0.4;        // A colour needs readings up to here
constexpr size_t minimumColourPoints = 20;
constexpr double leastError = 0.004, largestError = 0.12;
constexpr double largestUncertainty = 0.008;

double nodeLevel(int k) { return std::log(Response::top) - (nodes - 1 - k) * Response::spacing; }

// Interpolation weights of a level between two nodes.
struct Place { int node; double part; };
Place place(double level) {
    const double x = std::clamp((level - nodeLevel(0)) / Response::spacing, 0.0, double(nodes - 1));
    const int node = std::min(int(x), nodes - 2);
    return {node, x - node};
}

struct Point {
    size_t step;
    int colour;
    double a, b, difference, sigma;  // ln readings, ln ratio beyond nothing, its error
};

using Row = std::vector<double>;

// Solves the symmetric positive definite system in place; the last column is the right-hand side.
Row solve(std::vector<Row>& m) {
    const size_t n = m.size();
    for (size_t i = 0; i < n; ++i)
        for (size_t k = i + 1; k < n; ++k) {
            const double f = m[k][i] / m[i][i];
            if (f != 0) for (size_t j = i; j <= n; ++j) m[k][j] -= f * m[i][j];
        }
    Row x(n);
    for (size_t i = n; i-- > 0;) {
        double value = m[i][n];
        for (size_t j = i + 1; j < n; ++j) value -= m[i][j] * x[j];
        x[i] = value / m[i][i];
    }
    return x;
}

struct Fit {
    std::array<std::array<double, nodes>, 3> curve{};
    std::vector<double> ratio;
    double misfit = 0;
};

// The curves, or none, with each step's ratio and each colour's small departure from it.
Fit fitPoints(const std::vector<Point>& points, size_t steps, bool curved) {
    const size_t ratios = unknowns, tints = ratios + steps, count = tints + 3 * steps;
    Row x(count, 0.0);
    double misfit = 0;
    for (int pass = 0; pass < 12; ++pass) {
        std::vector<Row> m(count, Row(count + 1, 0.0));
        auto add = [&](const std::vector<std::pair<size_t, double>>& terms, double value, double weight) {
            for (const auto& [i, p] : terms) {
                for (const auto& [j, q] : terms) m[i][j] += weight * p * q;
                m[i][count] += weight * p * value;
            }
        };
        misfit = 0;
        for (const auto& p : points) {
            const auto a = place(p.a), b = place(p.b);
            const size_t base = size_t(p.colour) * nodes, tint = tints + 3 * p.step + size_t(p.colour);
            std::vector<std::pair<size_t, double>> terms{{ratios + p.step, 1}, {tint, 1}};
            if (curved)
                for (const auto& [at, sign] : {std::pair{b, 1.0}, std::pair{a, -1.0}}) {
                    terms.push_back({base + size_t(at.node), sign * (1 - at.part)});
                    terms.push_back({base + size_t(at.node) + 1, sign * at.part});
                }
            double predicted = 0;
            for (const auto& [i, q] : terms) predicted += q * x[i];
            const double r = (p.difference - predicted) / p.sigma;
            misfit += std::min(9.0, r * r);
            add(terms, p.difference, (pass ? 1 / (1 + r * r / 4) : 1) / (p.sigma * p.sigma));
        }
        for (size_t k = 0; k < steps; ++k) add({{ratios + k, 1}}, 0, 1e-3);  // A step may have no points
        for (size_t k = 0; k < 3 * steps; ++k) add({{tints + k, 1}}, 0, 1 / (colourError * colourError));
        for (int c = 0; c < 3; ++c) {
            const size_t base = size_t(c * nodes);
            std::vector<std::pair<size_t, double>> mean, slope;
            for (int k = 0; k < nodes; ++k) {
                const size_t i = base + size_t(k);
                add({{i, 1}}, 0, 100);
                if (k + 2 < nodes) add({{i, 1}, {i + 1, -2}, {i + 2, 1}}, 0, 1 / (roughness * roughness));
                if (nodeLevel(k) < std::log(linearBelow)) mean.push_back({i, 1});
            }
            for (size_t k = 0; k < mean.size(); ++k)
                slope.push_back({mean[k].first, double(k) - double(mean.size() - 1) / 2});
            add(mean, 0, 1e9);
            if (c == 1) add(slope, 0, 1e9);
        }
        x = solve(m);
    }
    Fit fit;
    if (curved)
        for (size_t c = 0; c < 3; ++c)
            for (size_t k = 0; k < size_t(nodes); ++k) fit.curve[c][k] = x[c * size_t(nodes) + k];
    fit.ratio.assign(x.begin() + std::ptrdiff_t(ratios), x.begin() + std::ptrdiff_t(tints));
    fit.misfit = misfit;
    return fit;
}

double unevenness(const RawFrame& frame) {
    if (!frame.shutter) return 0;
    return std::max(std::abs(frame.shutter->front() - 1), std::abs(frame.shutter->back() - 1));
}

ResponseFit measure(const std::vector<std::pair<const RawFrame*, const RawFrame*>>& pairs, double iso,
                    const Options& o) {
    ResponseFit result;
    result.iso = iso;
    std::vector<Point> points;
    size_t steps = 0;
    for (const auto& [a, b] : pairs) {
        const auto sites = ratioSites(*a, *b, o, strideFor(a->layout, 1'500'000), lowest);
        const auto range = ratioRange(*b, o, lowest);
        const auto ratio = balancedRatio(sites, std::log(b->effective / a->effective), range, 10 * minimumBin);
        if (ratio.count < 10 * minimumBin || !ratio.agreed) continue;
        std::map<std::pair<int, int>, std::vector<double>> bins;
        for (const auto& s : sites) {
            const double reach = 2 * std::min(s.q - range.low, range.high - s.q) - ratio.ratio;
            if (reach < 2 * noisiest || s.brightest + ratio.ratio >= range.clip || std::abs(s.d - ratio.ratio) > reach)
                continue;
            bins[{s.colour, int(std::floor(s.q / binWidth))}].push_back(s.d);
        }
        const size_t before = points.size();
        for (auto& [key, values] : bins) {
            if (values.size() < minimumBin) continue;
            const double centre = median(values);
            for (double& v : values) v = std::abs(v - centre);
            const double spread = 1.4826 * median(values);
            if (spread > noisiest) continue;
            const double q = (key.second + 0.5) * binWidth, error = 1.25 * spread / std::sqrt(double(values.size()));
            points.push_back({steps, key.first, q - ratio.ratio / 2, q + ratio.ratio / 2, centre,
                              std::hypot(error, pointError)});
        }
        if (points.size() > before) ++steps;
    }
    // A colour the light hardly holds never reaches the levels that show its curve. It takes green's.
    std::array<bool, 3> seen{true, true, true};
    for (int c = 0; c < 3; ++c) {
        size_t count = 0;
        double brightest = std::log(lowest);
        for (const auto& p : points)
            if (p.colour == c) {
                ++count;
                brightest = std::max(brightest, p.b);
            }
        if (count >= minimumColourPoints && brightest > std::log(brightEnough)) continue;
        if (c == 1) return result;  // The others are measured against green
        seen[size_t(c)] = false;
        points.erase(std::remove_if(points.begin(), points.end(), [&](const Point& p) { return p.colour == c; }),
                     points.end());
    }
    result.steps = steps;
    result.points = points.size();
    if (steps < minimumSteps || points.size() < minimumPoints) return result;
    const auto straight = fitPoints(points, steps, false), curved = fitPoints(points, steps, true);
    auto response = std::make_shared<Response>();
    response->curve = curved.curve;
    response->first.fill(0);
    response->last.fill(std::log(lowest));
    for (const auto& p : points) {
        response->first[size_t(p.colour)] = std::min(response->first[size_t(p.colour)], p.a);
        response->last[size_t(p.colour)] = std::max(response->last[size_t(p.colour)], p.b);
    }
    for (size_t c = 0; c < 3; ++c)
        if (!seen[c]) {
            response->curve[c] = response->curve[1];
            response->first[c] = response->first[1];
            response->last[c] = response->last[1];
        }
    // Something in the scene that changed between two frames (water, leaves, glare)
    // bends their ratio too, but not the same way in every step.
    double variance = 0;
    for (size_t left = 0; left < steps; ++left) {
        std::vector<Point> others;
        for (const auto& p : points)
            if (p.step != left) others.push_back(p);
        const auto fit = fitPoints(others, steps, true);
        double worst = 0;
        for (size_t c = 0; c < 3; ++c) {
            if (!seen[c]) continue;
            double sum = 0;
            for (int k = nodes / 2; k < nodes; ++k) sum += std::pow(fit.curve[c][size_t(k)] - curved.curve[c][size_t(k)], 2);
            worst = std::max(worst, sum / (nodes - nodes / 2));
        }
        variance += worst * double(steps - 1) / double(steps);
    }
    result.uncertainty = std::sqrt(variance);
    double largest = 0;
    for (int c = 0; c < 3; ++c) {
        for (int k = 0; k <= 100; ++k) largest = std::max(largest, std::abs(response->error(c, k / 100.0)));
    }
    // Used when it clearly explains the ratios, matters, and is no more than a sensor can be off.
    if (straight.misfit - curved.misfit < 100 || curved.misfit > 0.7 * straight.misfit || largest < leastError ||
        largest > largestError || !(result.uncertainty < largestUncertainty))
        return result;
    response->tabulate();
    result.response = response;
    return result;
}

void assign(const FrameGroups& groups, const std::vector<ResponseFit>& fits) {
    for (const auto& fit : fits)
        for (auto* group : groups)
            for (auto& frame : *group)
                if (frame.metadata.iso == fit.iso) frame.response = fit.response;
}

} // namespace

double Response::at(const std::array<double, nodes>& curve, double level) {
    const auto p = place(level);
    return curve[size_t(p.node)] * (1 - p.part) + curve[size_t(p.node) + 1] * p.part;
}

double Response::error(int colour, double reading) const {
    const auto c = size_t(colour);
    return at(curve[c], reading > 0 ? std::clamp(std::log(reading), first[c], last[c]) : first[c]);
}

void Response::tabulate() {
    for (int c = 0; c < 3; ++c) {
        auto& t = table[size_t(c)];
        t.resize(2049);
        for (size_t k = 0; k < t.size(); ++k) t[k] = float(std::exp(-error(c, double(k) / double(t.size() - 1))));
    }
}

std::vector<ResponseFit> measureResponse(const FrameGroups& groups, const Options& o) {
    std::map<double, ResponseFit> fits;
    for (const double uneven : unevenShutter) {
        std::map<double, std::vector<std::pair<const RawFrame*, const RawFrame*>>> pairs;
        for (auto* group : groups)
            for (size_t k = 0; k + 1 < group->size(); ++k) {
                const auto &a = (*group)[k], &b = (*group)[k + 1];
                if (a.metadata.iso == b.metadata.iso && unevenness(a) < uneven) pairs[a.metadata.iso].push_back({&a, &b});
            }
        for (const auto& [iso, list] : pairs)
            if (!fits.count(iso) || fits[iso].steps < minimumSteps) fits[iso] = measure(list, iso, o);
    }
    std::vector<ResponseFit> result;
    for (const auto& [iso, fit] : fits) result.push_back(fit);
    assign(groups, result);
    return result;
}

std::vector<ResponseFit> readResponse(const FrameGroups& groups, const Options& o, Warnings& warnings) {
    std::vector<ResponseFit> result;
    const auto& first = groups.front()->front();
    try {
        std::ifstream file(o.response);
        if (!file) throw std::runtime_error("cannot open it");
        auto report = nlohmann::json::parse(file);
        if (report.contains("result")) report = nlohmann::json(report["result"]);  // A project of the Mac app
        const auto model = report.at("model").get<std::string>();
        if (model != first.model) throw std::runtime_error("it is from another camera, " + model);
        for (const auto& entry : report.at("response").at("fits")) {
            if (!entry.at("applied").get<bool>()) continue;
            ResponseFit fit;
            fit.iso = entry.at("iso");
            auto response = std::make_shared<Response>();
            for (size_t c = 0; c < 3; ++c) {
                const auto excess = entry.at("excess").at(std::string(1, "RGB"[c])).get<std::vector<double>>();
                if (excess.size() != size_t(nodes)) throw std::runtime_error("its response has another form");
                for (size_t k = 0; k < size_t(nodes); ++k) {
                    if (!(std::abs(excess[k]) < 0.5)) throw std::runtime_error("its response is out of range");
                    response->curve[c][k] = std::log1p(excess[k]);
                }
                response->first[c] = nodeLevel(0);
                response->last[c] = nodeLevel(nodes - 1);
            }
            response->tabulate();
            fit.response = response;
            result.push_back(std::move(fit));
        }
        if (result.empty()) throw std::runtime_error("it measured no response");
    } catch (const std::exception& error) {
        throw std::runtime_error("--response " + o.response + ": " + error.what());
    }
    assign(groups, result);
    for (auto* group : groups)
        for (const auto& frame : *group)
            if (!frame.response) {
                warnings.push_back("--response " + o.response + " has none for ISO " +
                                   std::to_string(int(std::lround(frame.metadata.iso))) + "; taking it as linear there");
                return result;
            }
    return result;
}

} // namespace rawfuse
