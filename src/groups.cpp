#include "pipeline.h"

#include <nlohmann/json.hpp>

#include <cmath>
#include <fstream>
#include <future>
#include <stdexcept>
#include <unordered_map>

namespace rawfuse {
namespace {

using Json = nlohmann::json;

void validateKeys(const Json& object, std::initializer_list<const char*> allowed) {
    if (!object.is_object()) throw std::runtime_error("expected a JSON object");
    for (const auto& entry : object.items())
        if (std::find(allowed.begin(), allowed.end(), entry.key()) == allowed.end())
            throw std::runtime_error("unknown key: " + entry.key());
}

fs::path inputPath(const Json& value, const fs::path& directory) {
    const auto path = fs::path(value.get<std::string>());
    if (path.empty()) throw std::runtime_error("expected a nonempty input path");
    return (directory / path).lexically_normal();
}

Mask intersection(const Mask& a, Mask b) {
    if (a.empty()) return b;
    if (b.empty()) return a;
    for (size_t i = 0; i < a.size(); ++i) b[i] &= a[i];
    return b;
}

// Masks are empty when they select every site.
Mask unite(const Mask& a, const Mask& b) {
    if (a.empty() || b.empty()) return {};
    Mask result = a;
    for (size_t i = 0; i < b.size(); ++i) result[i] |= b[i];
    return result;
}

Mask subtract(const Mask& a, const Mask& b, size_t size) {
    if (b.empty()) return a;
    Mask result = a.empty() ? Mask(size, 1) : a;
    for (size_t i = 0; i < size; ++i) result[i] &= !b[i];
    return result;
}

int quality(const Site& site) {
    if (site.flags & missing) return 0;
    if (site.flags & lowerBound) return 1;
    if (site.flags & adjacentClipFallback) return 2;
    return 3;
}

// A group's weight at each pixel: 0 just outside the mask, rising smoothly to 1 over
// `feather` pixels inside it. The image's border is no edge. Empty: 1 everywhere.
std::vector<float> fade(const Mask& mask, const Layout& layout, double feather, unsigned threads) {
    if (mask.empty() || feather <= 0) return {};
    // Exact distances to the nearest excluded pixel, from those along the columns. They
    // only matter up to where the weight reaches 1.
    const double full = feather + 1;
    const int far = int(std::ceil(full));
    const size_t width = size_t(layout.width);
    std::vector<int> down(layout.size());
    for (size_t i = 0; i < down.size(); ++i)
        down[i] = !mask[i] ? 0 : i < width ? far : std::min(far, down[i - width] + 1);
    for (size_t i = down.size() - width; i-- > 0;) down[i] = std::min(down[i], down[i + width] + 1);
    std::vector<float> weight(layout.size());
    parallelRows(layout.height, threads, [&](int y) {
        const int* column = &down[layout.index(y, 0)];
        // The lower envelope of the parabolas (x - k)² + column[k]².
        auto height = [&](int k) { return double(column[k]) * column[k] + double(k) * k; };
        std::vector<int> centre(width);
        std::vector<double> from(width);
        size_t last = 0;
        for (int k = 1; k < layout.width; ++k) {
            auto meets = [&] { return (height(k) - height(centre[last])) / (2.0 * (k - centre[last])); };
            double start = meets();
            while (last > 0 && start <= from[last]) {
                --last;
                start = meets();
            }
            centre[++last] = k;
            from[last] = start;
        }
        for (size_t x = 0, k = 0; x < width; ++x) {
            while (k < last && from[k + 1] < double(x)) ++k;
            const double t = std::min(1.0, std::hypot(double(x) - centre[k], column[centre[k]]) / full);
            weight[layout.index(y, int(x))] = float(t * t * (3 - 2 * t));
        }
    });
    return weight;
}

// The product of two weights, either of which may be empty for 1 everywhere.
std::vector<float> times(std::vector<float> a, const std::vector<float>& b) {
    if (a.empty()) return b;
    for (size_t i = 0; i < b.size(); ++i) a[i] *= b[i];
    return a;
}

// Offset matching works on cells of matchCell² sites, per colour.
constexpr int matchCell = 32;
constexpr size_t matchMinimum = 16;
constexpr double matchRelativeVariance = 0.01;  // SNR of at least 10

bool precise(const Site& site) {
    return quality(site) == 3 && site.signal > 0 &&
           site.variance < matchRelativeVariance * double(site.signal) * site.signal;
}

// How well the offset is known. A scene that changed between the groups, or an
// exposure slightly off, disturbs a cell in proportion to its brightness; glare
// changes from cell to cell in proportion to itself. Only the ratio matters.
constexpr double sceneChange = 0.03, glareStep = 0.3;
constexpr double defaultStepError = 0.05;       // Where the overlap has too little glare to measure it
constexpr double ceilingQuantile = 0.05;
constexpr double maxChange = 0.7;              // Share of the signal that a scene change may take

struct Grid {
    int rows = 0, cols = 0;
    size_t size() const { return size_t(rows) * cols; }

    // Bilinear between cell centres.
    double at(const std::vector<double>& value, int y, int x) const {
        const double fy = std::clamp((y + 0.5) / matchCell - 0.5, 0.0, double(rows - 1));
        const double fx = std::clamp((x + 0.5) / matchCell - 0.5, 0.0, double(cols - 1));
        const int r0 = int(fy), c0 = int(fx);
        const int r1 = std::min(r0 + 1, rows - 1), c1 = std::min(c0 + 1, cols - 1);
        const double wy = fy - r0, wx = fx - c0;
        auto v = [&](int r, int c) { return value[size_t(r) * cols + c]; };
        return (1 - wy) * ((1 - wx) * v(r0, c0) + wx * v(r0, c1)) + wy * ((1 - wx) * v(r1, c0) + wx * v(r1, c1));
    }
    template <class F> void neighbours(size_t i, F&& f) const {
        const int r = int(i / cols), c = int(i % cols);
        if (r > 0) f(i - cols);
        if (r + 1 < rows) f(i + cols);
        if (c > 0) f(i - 1);
        if (c + 1 < cols) f(i + 1);
    }
};

// What the overlap says about one colour's offset, per cell. Cells that are not
// known hold only the ceiling: the group's own darkest signal there, which the
// offset, being part of it, cannot exceed.
struct OffsetCells {
    std::vector<double> difference, brightness, ceiling;
    std::vector<uint8_t> known;
};

struct OffsetField {
    Grid grid;
    std::array<std::vector<double>, 3> value, error;  // Offset and its relative error
    // What the offset leaves over next to the replaced area: the scene itself
    // changed, as a share of its brightness and in absolute terms.
    std::array<std::vector<double>, 3> change, changeLimit;

    // Takes the change of the scene out of a signal, in proportion to it, so that what
    // happened to a bright neighbour does not darken a dark place, and by no more than
    // was seen, so that it does not rescale something far brighter, such as the sun.
    double unchange(double signal, int y, int x, int colour) const {
        const double share = grid.at(change[colour], y, x), limit = grid.at(changeLimit[colour], y, x);
        return signal - std::copysign(std::min(std::abs(share) * std::max(signal, 0.0), limit), share);
    }

    // The group's signal without the offset. `local` holds the group's mean signal
    // of each colour around the site, or zero where a colour has none. Where the
    // offset is nearly all of the signal, its error is as large as the scene: the
    // colour then goes from the measured one to that of the offset, which is that of
    // the light that caused it, and the level stays positive.
    double correct(double signal, int y, int x, int colour, const RGB& local, bool& uncertain) const {
        RGB offset;
        double relative = 0;
        for (int c = 0; c < 3; ++c) {
            offset[c] = grid.at(value[c], y, x);
            relative = std::max(relative, grid.at(error[c], y, x));
        }
        const double own = offset[colour];
        if (own <= 0) return signal - own;
        double rest = signal / own - 1;  // In units of the offset, whose error is then `relative`
        if (rest > 100 * relative) return signal - own;
        if (*std::min_element(offset.begin(), offset.end()) > 0 && *std::min_element(local.begin(), local.end()) > 0) {
            RGB around;
            for (int c = 0; c < 3; ++c) around[c] = local[c] / offset[c] - 1;
            const double grey = (around[0] + around[1] + around[2]) / 3;
            const double trust = grey > 0 ? grey * grey / (grey * grey + relative * relative) : 0;
            uncertain = trust < 0.5;
            rest += (1 - trust) * (grey - around[colour]);
        } else uncertain = rest < relative;
        return own * (rest + std::sqrt(rest * rest + relative * relative)) / 2;
    }
};

// Minimises Σ weight·(value − target)² + Σ stiffness·(value_i − value_j)² over
// neighbours, below the ceiling: projected Gauss-Seidel with over-relaxation.
// `down` and `right` hold the stiffness towards the next row and column.
void relax(std::vector<double>& value, const std::vector<double>& target, const std::vector<double>& weight,
           const std::vector<double>& ceiling, const Grid& grid, const std::vector<double>& down,
           const std::vector<double>& right, double floor) {
    const size_t cols = size_t(grid.cols);
    // Optimal for a plain grid of this size.
    const double relaxation = 2 / (1 + std::sin(M_PI / std::max({grid.rows, grid.cols, 2})));
    for (int iteration = 0; iteration < 3000; ++iteration) {
        double change = 0;
        size_t i = 0;
        for (int r = 0; r < grid.rows; ++r)
            for (int c = 0; c < grid.cols; ++c, ++i) {
                double sum = weight[i] * target[i], total = weight[i];
                auto add = [&](double k, size_t j) { sum += k * value[j]; total += k; };
                if (r > 0) add(down[i - cols], i - cols);
                if (r + 1 < grid.rows) add(down[i], i + cols);
                if (c > 0) add(right[i - 1], i - 1);
                if (c + 1 < grid.cols) add(right[i], i + 1);
                if (total <= 0) continue;
                const double next = std::min(ceiling[i], value[i] + relaxation * (sum / total - value[i]));
                change = std::max(change, std::abs(next - value[i]) / (std::abs(next) + floor));
                value[i] = next;
            }
        if (change < 1e-3) break;
    }
}

// Offset of one colour in every cell, and its relative error. Needs a known cell.
void solveOffset(const OffsetCells& cells, OffsetField& field, int colour) {
    const auto& grid = field.grid;
    auto &value = field.value[colour], &error = field.error[colour];
    const size_t size = grid.size(), cols = size_t(grid.cols);
    std::vector<double> magnitudes;
    for (size_t i = 0; i < size; ++i) if (cells.known[i]) magnitudes.push_back(std::abs(cells.difference[i]));
    const double floor = std::max(0.02 * median(magnitudes), 1e-12);

    // Nearest known cell: the starting value and the distance the error grows with.
    value = cells.difference;
    std::vector<int> distance(size, -1);
    std::vector<size_t> queue;
    for (size_t i = 0; i < size; ++i) if (cells.known[i]) { distance[i] = 0; queue.push_back(i); }
    for (size_t head = 0; head < queue.size(); ++head)
        grid.neighbours(queue[head], [&](size_t j) {
            if (distance[j] >= 0) return;
            distance[j] = distance[queue[head]] + 1;
            value[j] = std::min(value[queue[head]], cells.ceiling[j]);
            queue.push_back(j);
        });

    // Plain interpolation between the known cells first; it gives the size of the
    // offset that the final stiffness and weights are relative to.
    std::vector<double> weight(size, 0.0);
    for (size_t i = 0; i < size; ++i) if (cells.known[i]) weight[i] = 1e6;
    const auto pinned = weight;
    const std::vector<double> even(size, 1.0);
    relax(value, cells.difference, weight, cells.ceiling, grid, even, even, floor);
    for (size_t i = 0; i < size; ++i)
        if (cells.known[i]) weight[i] = 1 / std::pow(std::max(sceneChange * cells.brightness[i], 0.05 * floor), 2);
    std::vector<double> down(size), right(size);
    for (int round = 0; round < 4; ++round) {
        auto between = [&](size_t i, size_t j) {
            return 4 / std::pow(glareStep * (std::abs(value[i]) + std::abs(value[j]) + 2 * floor), 2);
        };
        for (size_t i = 0; i < size; ++i) {
            if (i + cols < size) down[i] = between(i, i + cols);
            if (i + 1 < size) right[i] = between(i, i + 1);
        }
        relax(value, cells.difference, weight, cells.ceiling, grid, down, right, floor);
    }

    // The rest of the difference is the scene's own change; it fades in from the edge.
    const std::vector<double> unlimited(size, std::numeric_limits<double>::infinity());
    std::vector<double> share(size, 0.0), limit(size, 0.0);
    for (size_t i = 0; i < size; ++i) {
        if (!cells.known[i]) continue;
        const double rest = cells.difference[i] - value[i];
        const double group = cells.brightness[i] + cells.difference[i] / 2 - value[i];  // Its signal without glare
        share[i] = std::clamp(rest / std::max(group, 1e-3 * cells.brightness[i]), -maxChange, maxChange);
        limit[i] = std::abs(rest);
    }
    field.change[colour] = share;
    field.changeLimit[colour] = limit;
    relax(field.change[colour], share, pinned, unlimited, grid, even, even, 0.01);
    relax(field.changeLimit[colour], limit, pinned, unlimited, grid, even, even, floor);

    // The error one cell away from a measurement: how far known cells with strong
    // glare lie from the mean of the known cells on either side.
    std::vector<double> misses;
    auto compare = [&](size_t before, size_t i, size_t after) {
        if (!cells.known[before] || !cells.known[i] || !cells.known[after]) return;
        const double expected = (cells.difference[before] + cells.difference[after]) / 2;
        if (expected > cells.brightness[i] / 2) misses.push_back(std::abs(cells.difference[i] / expected - 1));
    };
    for (int r = 0; r < grid.rows; ++r)
        for (int c = 0; c < grid.cols; ++c) {
            const size_t i = size_t(r) * grid.cols + c;
            if (r > 0 && r + 1 < grid.rows) compare(i - grid.cols, i, i + grid.cols);
            if (c > 0 && c + 1 < grid.cols) compare(i - 1, i, i + 1);
        }
    double step = defaultStepError;
    if (misses.size() >= 30) {
        auto at = misses.begin() + ptrdiff_t(0.68 * double(misses.size()));
        std::nth_element(misses.begin(), at, misses.end());
        step = std::max(*at, 0.002);
    }
    error.resize(size);
    for (size_t i = 0; i < size; ++i) error[i] = std::min(1.0, step * std::max(1, distance[i]));
}

} // namespace

std::vector<InputGroup> readGroups(const fs::path& path) {
    try {
        std::ifstream file(path);
        if (!file) throw std::runtime_error("could not open manifest");
        const auto root = Json::parse(file);
        validateKeys(root, {"groups", "chart", "settings", "result"});  // The Mac app keeps all but the groups for itself
        const auto& entries = root.at("groups");
        if (!entries.is_array() || entries.empty() || entries.size() >= mixedSource)
            throw std::runtime_error("groups must be a nonempty array of up to 65534 input groups");

        const auto directory = fs::absolute(path).parent_path();
        std::vector<InputGroup> groups;
        std::unordered_map<std::string, size_t> indices;
        size_t totalFrames = 0;
        for (const auto& entry : entries) {
            validateKeys(entry, {"name", "frames", "valid_mask", "contribution_mask",
                                 "calibration_mask", "drift_mask", "calibration_reference", "ev",
                                 "match", "feather"});
            InputGroup group;
            group.name = entry.at("name").get<std::string>();
            if (group.name.empty() || indices.count(group.name))
                throw std::runtime_error("group names must be nonempty and unique");
            const auto& frames = entry.at("frames");
            if (!frames.is_array() || frames.empty())
                throw std::runtime_error(group.name + ": frames must be a nonempty array of paths");
            totalFrames += frames.size();
            if (totalFrames > 65535) throw std::runtime_error("too many frames");
            for (const auto& frame : frames) group.files.push_back(inputPath(frame, directory));
            if (entry.contains("valid_mask")) group.validMask = inputPath(entry.at("valid_mask"), directory);
            if (entry.contains("contribution_mask"))
                group.contributionMask = inputPath(entry.at("contribution_mask"), directory);
            if (entry.contains("calibration_mask"))
                group.calibrationMask = inputPath(entry.at("calibration_mask"), directory);
            if (entry.contains("drift_mask")) group.driftMask = inputPath(entry.at("drift_mask"), directory);

            if (entry.contains("ev")) {
                const auto& ev = entry.at("ev");
                if (ev == "auto") group.autoEV = true;
                else if (ev.is_array() && ev.size() == 3) group.ev = ev.get<RGB>();
                else if (ev.is_number()) {
                    const double neutral = ev.get<double>();
                    group.ev = RGB{neutral, neutral, neutral};
                } else throw std::runtime_error(group.name + ": ev must be auto, a number, or three RGB values");
            }
            if (entry.contains("match")) {
                const auto& match = entry.at("match");
                if (match != "offset" && match != "none")
                    throw std::runtime_error(group.name + ": match must be offset or none");
                group.matchOffset = match == "offset";
            }
            if (entry.contains("feather")) {
                group.feather = entry.at("feather").get<double>();
                if (!(group.feather >= 0 && group.feather <= 10000))
                    throw std::runtime_error(group.name + ": feather must be between 0 and 10000 pixels");
                if (group.feather > 0 && group.validMask.empty() && group.contributionMask.empty())
                    throw std::runtime_error(group.name + ": feather needs a valid_mask or a contribution_mask");
            }
            if (group.ev)
                for (const double ev : *group.ev)
                    if (!std::isfinite(ev) || ev < 0 || ev > 64)
                        throw std::runtime_error(group.name + ": ev must be between 0 and 64");
            const bool hasCalibration = !group.calibrationMask.empty() || !group.driftMask.empty() ||
                                        entry.contains("calibration_reference");
            if (hasCalibration && !group.ev && !group.autoEV)
                throw std::runtime_error(group.name + ": calibration settings require ev");
            if (group.autoEV || hasCalibration) {
                group.calibrationReference = entry.value("calibration_reference", groups.empty() ?
                                                         group.name : groups.front().name);
                if (group.calibrationReference.empty())
                    throw std::runtime_error(group.name + ": calibration_reference must be nonempty");
            }
            indices.emplace(group.name, groups.size());
            groups.push_back(std::move(group));
        }
        for (const auto& group : groups) {
            if (group.calibrationReference.empty()) continue;
            const auto ref = indices.find(group.calibrationReference);
            if (ref == indices.end() || groups[ref->second].autoEV || groups[ref->second].ev)
                throw std::runtime_error(group.name + ": calibration_reference must name an unattenuated group");
        }
        return groups;
    } catch (const std::exception& error) {
        throw std::runtime_error(path.string() + ": " + error.what());
    }
}

GroupMerge mergeGroups(const FrameGroups& frames, const Sidecars& sidecars,
                       const Options& o, Warnings& warnings, std::vector<PixelTrace>& traces) {
    const auto& validity = sidecars.valid;
    const auto layout = frames.front()->front().layout;
    // A group's mosaics are needed by its own contribution merge and by any
    // later group that calibrates against it. Release them after that use.
    std::vector<size_t> lastUse(frames.size());
    for (size_t g = 0; g < frames.size(); ++g) {
        lastUse[g] = std::max(lastUse[g], g);
        if (o.groups[g].calibrationReference.empty()) continue;
        for (size_t r = 0; r < frames.size(); ++r)
            if (o.groups[r].name == o.groups[g].calibrationReference) lastUse[r] = std::max(lastUse[r], g);
    }
    // The mosaic has one site per pixel; the full-colour merge (--demosaic
    // splat) three, pixel-major. Masks are per pixel.
    const size_t channels = o.demosaic == "splat" ? 3 : 1;
    auto colourOf = [&](int y, int x, size_t channel) {
        return channels == 1 ? layout.colour(y, x) : int(channel);
    };
    GroupMerge result;
    result.groups.resize(frames.size());
    result.sources.resize(layout.size() * channels);
    result.mosaic.sites.resize(layout.size() * channels, {0, 0, uint16_t(missing | uncovered), 0});
    Mask shadows(layout.size() * channels);
    // How much of a site the groups so far cover. Later groups blend in for the rest.
    // Empty without feathering or grey masks, when every group covers its sites fully.
    std::vector<float> coverage;
    bool blends = false;
    for (size_t g = 0; g < frames.size(); ++g)
        blends |= o.groups[g].feather > 0 || !sidecars.validStrength[g].empty() || !sidecars.contributionStrength[g].empty();
    if (blends)
        coverage.resize(layout.size() * channels);
    auto coveredAt = [&](size_t j) { return coverage.empty() ? 1.0f : coverage[j]; };
    Options automaticReference = o;
    automaticReference.reference = 0;
    for (size_t g = 0; g < frames.size(); ++g) {
        const auto& group = o.groups[g];
        auto& groupResult = result.groups[g];
        const bool attenuated = group.autoEV || group.ev.has_value();
        if (group.ev) groupResult.ev = *group.ev;
        if (!group.calibrationReference.empty()) {
            const size_t ref = size_t(std::find_if(o.groups.begin(), o.groups.end(), [&](const InputGroup& a) {
                return a.name == group.calibrationReference;
            }) - o.groups.begin());
            const auto& drift = sidecars.drift[g];
            const auto mask = subtract(intersection(validity[g],
                intersection(validity[ref], sidecars.calibration[g])), drift, layout.size());
            const auto driftSites = drift.empty() ? Mask() : intersection(validity[ref], drift);
            const auto selection = driftSites.empty() ? mask : unite(mask, driftSites);
            auto reference = mergePlain(*frames[ref], ref ? automaticReference : o, selection);
            try {
                groupResult.calibration = calibrateND(reference, *frames[ref], *frames[g], mask,
                                                     driftSites, group.ev, group.name, o, warnings);
            } catch (const std::exception& error) {
                throw std::runtime_error(group.name + ": " + error.what());
            }
            groupResult.ev = groupResult.calibration->ev;
        }

        // The group is merged wherever it is valid. Inside its contribution mask it
        // replaces equal-quality samples; everywhere else it only fills sites that
        // earlier groups measured worse.
        const auto& contributionMask = sidecars.contribution[g];
        const auto& selection = validity[g];
        const auto& options = g ? automaticReference : o;
        auto contribution = channels == 1 ? mergePlain(*frames[g], options, selection, true)
                                          : mergeSplat(*frames[g], options, selection, true);
        if (!g) result.mosaic.reference = contribution.reference;
        RGB gain = unitWB;
        for (int c = 0; c < 3; ++c) gain[c] = std::exp2(groupResult.ev[c]);
        for (auto& trace : traces) {
            GroupTrace t;
            t.merged = contribution.sites[layout.index(trace.at.row, trace.at.col) * channels +
                (channels == 1 ? 0 : size_t(layout.colour(trace.at.row, trace.at.col)))];
            t.frames = traceSite(*frames[g], contribution.reference, trace.at.row, trace.at.col, t.merged, options);
            if (attenuated) t.gain = gain[size_t(layout.colour(trace.at.row, trace.at.col))];
            trace.groups.push_back(std::move(t));
        }
        auto replacesAt = [&](size_t i) { return !g || (!contributionMask.empty() && contributionMask[i]); };
        const auto validWeight = times(fade(selection, layout, group.feather, o.threads), sidecars.validStrength[g]);
        const auto replaceWeight = g ? times(fade(contributionMask, layout, group.feather, o.threads), sidecars.contributionStrength[g])
                                     : std::vector<float>();
        auto weightAt = [&](size_t i) { return validWeight.empty() ? 1.0f : validWeight[i]; };

        // An additive offset between this group and the composite so far (the open
        // bracket's glare veil against a blocked bracket, for example), measured
        // outside the replacement area where both are precise.
        std::optional<OffsetField> field;
        if (g && group.matchOffset) {
            OffsetField f;
            f.grid = {(layout.height + matchCell - 1) / matchCell, (layout.width + matchCell - 1) / matchCell};
            const size_t cells = f.grid.size();
            std::array<OffsetCells, 3> measured;
            for (auto& m : measured) {
                m.difference.assign(cells, 0);
                m.brightness.assign(cells, 0);
                m.ceiling.assign(cells, std::numeric_limits<double>::infinity());
                m.known.assign(cells, 0);
            }
            std::vector<size_t> rowSamples(f.grid.rows);
            parallelRows(f.grid.rows, o.threads, [&](int cellRow) {
                struct Samples { std::vector<float> difference, brightness, inserted; };
                std::vector<std::array<Samples, 3>> samples(f.grid.cols);
                const int end = std::min(layout.height, (cellRow + 1) * matchCell);
                for (int y = cellRow * matchCell; y < end; ++y)
                    for (int x = 0; x < layout.width; ++x) {
                        const size_t i = layout.index(y, x);
                        if (!selection.empty() && !selection[i]) continue;
                        const bool replaces = replacesAt(i);
                        for (size_t channel = 0; channel < channels; ++channel) {
                            const size_t j = i * channels + channel;
                            const auto& before = result.mosaic.sites[j];
                            const auto& site = contribution.sites[j];
                            const int colour = colourOf(y, x, channel);
                            const double signal = site.signal * (attenuated ? gain[colour] : 1);
                            auto& s = samples[x / matchCell][colour];
                            const bool partly = coveredAt(j) < 1;  // Not measured either: the group shows there
                            if (quality(site) > 1 && (replaces || partly || quality(before) < 2)) s.inserted.push_back(float(signal));
                            if (replaces || partly || !precise(before) || !precise(site)) continue;
                            s.difference.push_back(float(signal - before.signal));
                            s.brightness.push_back(float((signal + before.signal) / 2));
                        }
                    }
                auto quantile = [](std::vector<float>& values, double q) {
                    auto at = values.begin() + ptrdiff_t(q * double(values.size()));
                    std::nth_element(values.begin(), at, values.end());
                    return double(*at);
                };
                for (int c = 0; c < f.grid.cols; ++c)
                    for (int colour = 0; colour < 3; ++colour) {
                        auto& s = samples[c][colour];
                        auto& m = measured[colour];
                        const size_t cell = size_t(cellRow) * f.grid.cols + c;
                        rowSamples[cellRow] += s.difference.size();
                        // A full-colour merge has a sample of each colour at every pixel,
                        // interpolated from a quarter (red, blue) or half (green) as many
                        // sites; the minimum counts sites, as in the mosaic.
                        const size_t perSite = channels == 1 ? 1 : colour == 1 ? 2 : 4;
                        if (s.difference.size() >= matchMinimum * perSite) {
                            m.difference[cell] = quantile(s.difference, 0.5);
                            m.brightness[cell] = quantile(s.brightness, 0.5);
                            m.known[cell] = 1;
                        } else if (s.inserted.size() >= matchMinimum * perSite)
                            m.ceiling[cell] = std::max(0.0, quantile(s.inserted, ceilingQuantile));
                    }
            });
            OffsetMatch match;
            for (const size_t n : rowSamples) match.samples += n;
            for (int c = 0; c < 3; ++c) {
                for (const auto k : measured[c].known) match.knownCells += k;
                match.anchored[c] = std::find(measured[c].known.begin(), measured[c].known.end(), 1) != measured[c].known.end();
            }
            if (std::all_of(match.anchored.begin(), match.anchored.end(), [](bool a) { return a; })) {
                std::array<std::future<void>, 3> colours;
                for (int c = 0; c < 3; ++c)
                    colours[c] = std::async(o.threads > 1 ? std::launch::async : std::launch::deferred,
                                            [&, c] { solveOffset(measured[c], f, c); });
                for (auto& colour : colours) colour.get();
                field = std::move(f);
            }
            groupResult.match = match;
        }

        // The group's site at the composite's level: attenuation undone, offset removed.
        auto matched = [&](int y, int x, size_t channel, float& uncorrected, bool& uncertain) {
            auto site = contribution.sites[layout.index(y, x) * channels + channel];
            const int rank = quality(site);
            const int colour = colourOf(y, x, channel);
            if (attenuated) {
                const double factor = gain[colour];
                site.signal = float(site.signal * factor);
                site.variance = float(site.variance * factor * factor);
                if (!std::isfinite(site.signal) || !std::isfinite(site.variance))
                    throw std::runtime_error(group.name + ": attenuation correction overflows float32");
                site.flags |= fromND;
            }
            uncorrected = site.signal;
            if (field && rank > 1) {
                // The group's mean of each colour here: the pixel itself, or in the
                // mosaic the 3 × 3 sites around it.
                RGB local{}, count{};
                const int reach = channels == 1 ? 1 : 0;
                for (int yy = std::max(0, y - reach); yy <= std::min(layout.height - 1, y + reach); ++yy)
                    for (int xx = std::max(0, x - reach); xx <= std::min(layout.width - 1, x + reach); ++xx)
                        for (size_t k = 0; k < channels; ++k) {
                            const auto& near = contribution.sites[layout.index(yy, xx) * channels + k];
                            if (quality(near) < 2) continue;
                            const int c = colourOf(yy, xx, k);
                            local[c] += near.signal * (attenuated ? gain[c] : 1);
                            ++count[c];
                        }
                for (int c = 0; c < 3; ++c) if (count[c] > 0) local[c] /= count[c];
                site.signal = float(field->unchange(
                    field->correct(site.signal, y, x, colour, local, uncertain), y, x, colour));
            } else if (field) {
                // A clipping bound only says "at least this": subtract, down to zero.
                const double offset = field->grid.at(field->value[colour], y, x);
                site.signal = float(offset > 0 ? std::max(0.0, site.signal - offset) : site.signal - offset);
            }
            return site;
        };
        // A measurement well below an earlier clipping bound contradicts it: the scene,
        // glare, masks or attenuation differ.
        auto contradicts = [](const Site& site, const Site& bound) { return site.signal < 0.9f * bound.signal; };

        // A filling group and the earlier ones may disagree about a clipped spot, and by
        // colour: green is brighter than red there, so it clips first and is confirmed or
        // contradicted on its own. Decided site by site, the colours would come from
        // different groups, and a cloud that has moved on would turn green or pink. The
        // clipped sites around a site decide for all of them instead: if the group
        // confirms any, it supplies them all; if it only contradicts, all stay as they are.
        enum : uint8_t { undecided, keeps, supplies };
        Mask verdict;
        if (g) {
            verdict.assign(layout.size(), undecided);
            parallelRows(layout.height, o.threads, [&](int y) {
                for (int x = 0; x < layout.width; ++x) {
                    const size_t i = layout.index(y, x);
                    if ((!selection.empty() && !selection[i]) || replacesAt(i)) continue;
                    for (size_t channel = 0; channel < channels; ++channel) {
                        const size_t j = i * channels + channel;
                        if (quality(result.mosaic.sites[j]) != 1 || quality(contribution.sites[j]) < 1) continue;
                        float uncorrected = 0;
                        bool uncertain = false;
                        const auto site = matched(y, x, channel, uncorrected, uncertain);
                        verdict[i] = std::max<uint8_t>(verdict[i], contradicts(site, result.mosaic.sites[j]) ? keeps : supplies);
                    }
                }
            });
        }
        const int around = std::max(1, o.clipDilate);  // At least 3 × 3 sites, which hold every colour
        auto verdictAt = [&](int y, int x) {
            uint8_t result = undecided;
            for (int v = std::max(0, y - around); v <= std::min(layout.height - 1, y + around); ++v)
                for (int u = std::max(0, x - around); u <= std::min(layout.width - 1, x + around); ++u)
                    result = std::max<uint8_t>(result, verdict[layout.index(v, u)]);
            return result;
        };

        struct RowMatch {
            size_t corrected = 0, unresolved = 0, uncertain = 0;
            std::array<std::vector<float>, 3> offset, share;
        };
        // Inserted sites are counted whenever matching is on, also when no field
        // could be built, so the report shows what stayed uncorrected.
        const bool matching = groupResult.match.has_value();
        std::vector<RowMatch> rowMatch(matching ? layout.height : 0);
        struct Taken { double share = 0, signal = 0; };
        std::unordered_map<size_t, Taken> taken;  // By the traced sites; each worker writes only its own
        auto tracedSite = [&](const PixelTrace& trace) {
            return layout.index(trace.at.row, trace.at.col) * channels +
                   (channels == 1 ? 0 : size_t(layout.colour(trace.at.row, trace.at.col)));
        };
        for (const auto& trace : traces) taken[tracedSite(trace)];
        parallelRows(layout.height, o.threads, [&](int y) {
            for (int x = 0; x < layout.width; ++x)
            for (size_t channel = 0; channel < channels; ++channel) {
                const size_t i = layout.index(y, x), j = i * channels + channel;
                if (!selection.empty() && !selection[i]) continue;
                auto& current = result.mosaic.sites[j];
                auto site = contribution.sites[j];
                const bool replaces = replacesAt(i);
                const int rank = quality(site), held = quality(current);
                const float weight = weightAt(i), covered = coveredAt(j);
                if (rank < held || (rank == held && rank > 1 && !replaces && weight <= covered)) continue;
                if (rank == 0) {
                    current = site;
                    continue;
                }
                if (held == 2 && !replaces && verdictAt(y, x) == keeps) {
                    current.flags |= inconsistent;
                    continue;
                }
                const int colour = colourOf(y, x, channel);
                bool uncertain = false;
                float uncorrected = 0;
                site = matched(y, x, channel, uncorrected, uncertain);
                const double offset = double(uncorrected) - site.signal;
                // Between two clipping bounds, keep the more informative (higher) one.
                if (rank == 1 && held == 1 && site.signal <= current.signal) continue;
                // A contribution mask asks for this group even where it contradicts a bound.
                if (rank > 1 && held == 1 && contradicts(site, current)) {
                    if (!replaces && verdictAt(y, x) == keeps) {
                        current.flags |= inconsistent;
                        continue;
                    }
                    site.flags |= inconsistent;
                }
                // Between measurements of equal quality a feathered edge blends: the group
                // takes the weight it replaces with, and what the earlier ones leave uncovered.
                double share = 1;
                if (rank == held && rank > 1) {
                    const double over = !replaces ? 0 : replaceWeight.empty() ? weight : std::min(weight, replaceWeight[i]);
                    const double kept = (1 - over) * covered;
                    const double added = over + std::max(0.0, weight - over - kept);
                    share = added / (added + kept);
                    if (!coverage.empty()) coverage[j] = float(added + kept);
                } else if (!coverage.empty()) coverage[j] = weight;
                if (!taken.empty())
                    if (const auto at = taken.find(j); at != taken.end()) at->second = {share, site.signal};
                if (share < 1) {
                    current.signal = float(share * site.signal + (1 - share) * current.signal);
                    current.variance = float(share * share * site.variance + (1 - share) * (1 - share) * current.variance);
                    current.flags |= site.flags;
                    current.frames = std::max(current.frames, site.frames);
                    result.sources[j] = mixedSource;
                    shadows[j] |= contribution.shadowSites[j];
                } else {
                    current = site;
                    result.sources[j] = uint32_t(g + 1);
                    shadows[j] = contribution.shadowSites[j];
                }
                if (!matching) continue;
                auto& row = rowMatch[y];
                if (!field) {
                    ++row.unresolved;
                    continue;
                }
                ++row.corrected;
                row.uncertain += uncertain;
                row.offset[colour].push_back(float(offset));
                if (uncorrected > 0) row.share[colour].push_back(float(offset / uncorrected));
            }
        });
        for (auto& trace : traces) {
            const size_t j = tracedSite(trace);
            trace.composite = result.mosaic.sites[j];
            auto& t = trace.groups.back();
            const auto [share, signal] = taken.at(j);
            if (share == 0) continue;
            for (auto& earlier : trace.groups) earlier.share *= 1 - share;
            t.share = share;
            if (field) t.offset = double(t.merged.signal) * t.gain - signal;
        }
        if (matching) {
            auto& match = *groupResult.match;
            std::array<std::vector<double>, 3> offsets, shares;
            for (auto& row : rowMatch) {
                match.corrected += row.corrected;
                match.unresolved += row.unresolved;
                match.uncertain += row.uncertain;
                for (int c = 0; c < 3; ++c) {
                    offsets[c].insert(offsets[c].end(), row.offset[c].begin(), row.offset[c].end());
                    shares[c].insert(shares[c].end(), row.share[c].begin(), row.share[c].end());
                }
            }
            for (int c = 0; c < 3; ++c) {
                if (!offsets[c].empty()) match.median[c] = median(offsets[c]);
                if (!shares[c].empty()) match.share[c] = median(shares[c]);
            }
            match.status = !match.corrected && !match.unresolved ? "no_sites" :
                           !field ? "no_overlap" : "corrected";
        }
        for (size_t r = 0; r <= g; ++r)
            if (lastUse[r] == g) releaseMosaics(*frames[r]);
    }
    for (size_t i = 0; i < result.sources.size(); ++i) {
        result.mosaic.shadow += shadows[i];
        if (result.sources[i] == mixedSource) ++result.blendedSites;
        else if (result.sources[i]) {
            auto& group = result.groups[result.sources[i] - 1];
            if (result.mosaic.sites[i].flags & lowerBound) ++group.boundSites;
            else ++group.measuredSites;
        }
    }
    return result;
}
}
