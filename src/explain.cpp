#include "explain.h"

#include <cmath>
#include <iomanip>
#include <ostream>
#include <sstream>

namespace rawfuse {
namespace {

using Json = nlohmann::ordered_json;

const char* stateName(SampleState state) {
    switch (state) {
    case SampleState::usable: return "usable";
    case SampleState::aboveHigh: return "near white";
    case SampleState::clipped: return "clipped";
    case SampleState::adjacentClip: return "beside clip";
    case SampleState::missing: return "masked or missing";
    }
    return "";
}

std::vector<std::string> flagNames(uint32_t flags) {
    constexpr std::pair<uint32_t, const char*> names[] = {
        {lowerBound, "LOWER_BOUND"}, {fromND, "FROM_ND"}, {moving, "MOVING"}, {filled, "FILLED"},
        {missing, "MISSING"}, {inconsistent, "INCONSISTENT"}, {floored, "FLOORED"},
        {adjacentClipFallback, "ADJACENT_CLIP_FALLBACK"}, {uncovered, "UNCOVERED"},
        {reconstructed, "RECONSTRUCTED"}, {edgeRatio, "EDGE_RATIO"}};
    std::vector<std::string> result;
    for (const auto& [bit, name] : names) if (flags & bit) result.push_back(name);
    return result;
}

std::string num(double value, int digits = 6) {
    if (!std::isfinite(value)) return "-";
    std::ostringstream text;
    text << std::setprecision(digits) << value;
    return text.str();
}

std::string triplet(const RGB& v) { return "R " + num(v[0]) + "  G " + num(v[1]) + "  B " + num(v[2]); }

std::string flagText(uint32_t flags) {
    std::string text;
    for (const auto& name : flagNames(flags)) text += (text.empty() ? "" : " ") + name;
    return text.empty() ? "none" : text;
}

Json finite(double value) { return std::isfinite(value) ? Json(value) : Json(nullptr); }

Json siteReport(const Site& site) {
    return {{"value", site.signal}, {"sigma", std::sqrt(double(site.variance))}, {"frames", site.frames},
            {"flags", flagNames(site.flags)}};
}

double neighbour(const PixelTrace& t, Point p) {
    return t.neighbours[size_t(p.row - t.at.row + 1) * 3 + size_t(p.col - t.at.col + 1)];
}

} // namespace

void printExplanation(std::ostream& out, const PixelTrace& t, const ExplainContext& c) {
    const auto& layout = c.reference.layout;
    const char own = "RGB"[layout.colour(t.at.row, t.at.col)];
    const auto cell = [&](const std::string& text, int width) { out << std::setw(width) << text; };
    const auto& orientation = c.reference.orientation;
    const auto seen = orientation.toUpright(t.at, layout);
    out << "\nPixel row " << seen.row << ", col " << seen.col;
    if (orientation.any()) out << " (on the sensor row " << t.at.row << ", col " << t.at.col << ")";
    out << ": a " << own << " site of the "
        << layout.pattern() << " mosaic\n";

    bool curved = false;
    for (const auto& group : t.groups) for (const auto& f : group.frames) curved |= f.response != 1;
    out << "\n1. Read each frame: x = (raw - black - dark) / (white - black)" << (curved ? " / response" : "")
        << ", rate L = x / exposure\n";
    for (size_t g = 0; g < t.groups.size(); ++g) {
        const auto& group = t.groups[g];
        out << "   " << c.options.groups[g].name << "\n     frame       raw     black     white"
            << (curved ? "  response" : "") << "  exposure s"
            << "           x        rate   +/- noise   weight  state\n";
        for (const auto& f : group.frames) {
            cell("#" + std::to_string(f.input), 10);
            cell(f.interpolated ? "moved" : num(f.raw), 10);
            cell(num(f.black), 10);
            cell(num(f.white), 10);
            if (curved) cell(num(f.response, 5), 10);
            cell(num(f.exposure), 12);
            cell(num(f.fraction), 12);
            cell(num(f.rate), 12);
            cell(num(f.sigma, 3), 12);
            cell(f.weight > 0 ? num(100 * f.weight, 3) + "%" : "-", 9);
            out << "  " << stateName(f.state) << '\n';
        }
        out << "     merged rate " << num(group.merged.signal) << " +/- "
            << num(std::sqrt(double(group.merged.variance)), 3) << ", flags " << flagText(group.merged.flags) << '\n';
    }

    out << "\n2. Combine the groups\n";
    for (size_t g = 0; g < t.groups.size(); ++g) {
        const auto& group = t.groups[g];
        out << "   " << c.options.groups[g].name << ": ";
        if (group.share == 0) out << "not used (an earlier group measured this site as well or better, or it is masked)\n";
        else {
            out << num(group.merged.signal);
            if (group.gain != 1) out << " x " << num(group.gain) << " (filter, " << num(std::log2(group.gain), 4) << " EV)";
            if (group.offset != 0) out << " - " << num(group.offset) << " (offset matched to earlier groups)";
            out << " = " << num(group.merged.signal * group.gain - group.offset);
            if (group.share < 1) out << ", " << num(100 * group.share, 3) << "% of the blend at a soft edge";
            out << '\n';
        }
    }
    out << "\n3. Flat field: " << num(t.composite.signal) << " x " << num(t.flatGain) << " = "
        << num(t.composite.signal * t.flatGain) << '\n';
    if (t.repaired.signal != float(t.composite.signal * t.flatGain) || t.repaired.flags != t.composite.flags)
        out << "   Repair and highlights: now " << num(t.repaired.signal) << ", flags " << flagText(t.repaired.flags) << '\n';

    if (const auto fringe = orientation.toUpright(t.fringe); fringe[0] != 0 || fringe[1] != 0)
        out << "   Chromatic aberration: the lens puts this point's " << own << ' ' << num(fringe[0], 3) << " rows, "
            << num(fringe[1], 3) << " cols away; corrected: " << num(t.aligned.signal) << '\n';

    if (t.planes) out << "\n4. Every colour was merged at this pixel (--demosaic splat), no demosaic\n";
    else {
        out << "\n4. Demosaic (" << c.options.demosaic << (t.edge ? ", steep-edge estimate" : "")
            << "): the other two colours come from the neighbours\n";
        for (int dy = -1; dy <= 1; ++dy) {
            out << "   ";
            for (int dx = -1; dx <= 1; ++dx) {
                const Point p = orientation.toSensor({seen.row + dy, seen.col + dx}, layout);
                const double value = neighbour(t, p);
                cell(std::isfinite(value) ? std::string(1, "RGB"[layout.colour(p.row, p.col)]) + " " + num(value) : "-", 15);
            }
            out << '\n';
        }
    }
    out << "   camera RGB   " << triplet(t.camera) << '\n';

    if (c.options.space == "aces") {
        const auto& wb = c.colour.wb;
        const RGB balanced{t.camera[0] * wb[0], t.camera[1] * wb[1], t.camera[2] * wb[2]};
        out << "\n5. White balance (" << c.options.wb << ")\n   multipliers  " << triplet(wb)
            << "\n   balanced     " << triplet(balanced) << "\n\n6. Matrix to ACES AP0 (" << c.colour.method;
        if (!c.colour.illuminant.empty()) out << ", illuminant " << c.colour.illuminant;
        out << ")\n";
        for (int r = 0; r < 3; ++r) {
            const auto& m = (*c.colour.matrix)[size_t(r)];
            double sum = 0;
            out << "   " << "RGB"[r] << " =";
            for (size_t k = 0; k < 3; ++k) {
                sum += m[k] * balanced[k];
                out << (k ? (m[k] < 0 ? " - " : " + ") : (m[k] < 0 ? " -" : " "))
                    << num(std::abs(m[k]), 4) << " x " << num(balanced[k]);
            }
            out << " = " << num(sum) << '\n';
        }
    }
    out << "\n" << (c.options.space == "aces" ? 7 : 5) << ". Output scale x " << num(c.scale) << " (--normalize "
        << c.options.normalize << ")\n   " << (c.options.space == "aces" ? "ACES AP0     " : "camera RGB   ")
        << triplet(t.output) << "\n   flags " << flagText(t.flags) << '\n';
}

Json explanationReport(const PixelTrace& t, const ExplainContext& c) {
    Json groups = Json::array();
    for (size_t g = 0; g < t.groups.size(); ++g) {
        const auto& group = t.groups[g];
        Json frames = Json::array();
        for (const auto& f : group.frames)
            frames.push_back({{"input", f.input}, {"state", stateName(f.state)}, {"interpolated", f.interpolated},
                              {"raw", finite(f.raw)}, {"black", f.black}, {"white", f.white},
                              {"response", f.response}, {"exposure", f.exposure}, {"fraction", finite(f.fraction)}, {"rate", finite(f.rate)},
                              {"sigma", finite(f.sigma)}, {"weight", f.weight}});
        groups.push_back({{"name", c.options.groups[g].name}, {"frames", std::move(frames)},
                          {"merged", siteReport(group.merged)}, {"used", group.share > 0}, {"share", group.share},
                          {"gain", group.gain}, {"offset", group.offset}});
    }
    const auto& layout = c.reference.layout;
    const auto& orientation = c.reference.orientation;
    const auto seen = orientation.toUpright(t.at, layout);
    Json neighbours = Json::array();
    for (int k = 0; k < 9; ++k)
        neighbours.push_back(finite(neighbour(t, orientation.toSensor({seen.row + k / 3 - 1, seen.col + k % 3 - 1}, layout))));
    return {{"row", seen.row}, {"col", seen.col}, {"sensor_row", t.at.row}, {"sensor_col", t.at.col},
            {"site_colour", std::string(1, "RGB"[layout.colour(t.at.row, t.at.col)])},
            {"groups", std::move(groups)}, {"composite", siteReport(t.composite)}, {"flat_field_gain", t.flatGain},
            {"repaired", siteReport(t.repaired)}, {"chromatic_shift", orientation.toUpright(t.fringe)},
            {"aligned", siteReport(t.aligned)}, {"neighbours_3x3", t.planes ? Json(nullptr) : neighbours},
            {"camera_rgb", t.camera}, {"scale", c.scale}, {"output_rgb", t.output}, {"flags", flagNames(t.flags)}};
}
}
