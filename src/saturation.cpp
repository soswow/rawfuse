#include "pipeline.h"

#include <cmath>
#include <sstream>

// Where the sensor stops, when that is below the white level its file states.
//
// A sensor that saturates below the stated white level piles its clipped sites up
// at one value that passes for a measurement. A pile alone proves nothing (a flat
// bright patch makes one too), so the bracket has to confirm it: either frames of
// different exposure stop at the same value, which no scene does, or a shorter
// frame shows that the piled sites were brighter than the value they read.
namespace rawfuse {
namespace {

constexpr double pileWidth = 0.01;          // Of the raw range: room for noise at saturation
constexpr size_t minimumPile = 200, ignoredTop = 20;
constexpr double pileContrast = 10;         // Against the ten times wider range below the pile
constexpr double distinctExposure = 1.5, provenExcess = 1.25;

double range(const RawFrame& frame) { return frame.white - frame.meanBlack(); }

struct Top {
    double value = 0;  // Highest raw value reached by more than a few sites
    bool pile = false;
};

std::array<Top, 3> findTops(const RawFrame& frame, const Options& o) {
    const auto& layout = frame.layout;
    constexpr int bands = 16;
    std::array<std::array<std::vector<uint32_t>, 3>, bands> parts;
    parallelRows(bands, o.threads, [&](int band) {
        auto& counts = parts[size_t(band)];
        for (auto& c : counts) c.assign(65536, 0);
        const int end = int(int64_t(layout.height) * (band + 1) / bands);
        for (int y = int(int64_t(layout.height) * band / bands); y < end; ++y)
            for (int x = 0; x < layout.width; ++x) ++counts[size_t(layout.colour(y, x))][frame.raw(y, x)];
    });
    std::array<Top, 3> result;
    const int width = std::max(1, int(pileWidth * range(frame)));
    for (size_t c = 0; c < 3; ++c) {
        std::vector<uint64_t> total(65536);
        for (const auto& part : parts) for (size_t v = 0; v < total.size(); ++v) total[v] += part[c][v];
        uint64_t above = 0;
        int top = 65535;
        while (top > 0 && (above += total[size_t(top)]) <= ignoredTop) --top;
        uint64_t pile = above, below = 0;
        for (int v = top - 1; v >= std::max(0, top - width); --v) pile += total[size_t(v)];
        for (int v = top - width - 1; v >= std::max(0, top - 11 * width); --v) below += total[size_t(v)];
        result[c] = {double(top), pile >= minimumPile && double(pile) >= pileContrast * double(below)};
    }
    return result;
}

// Whether the shorter frame shows that the sites piled at `top` in the longer one
// were brighter than that value.
bool provesClipping(const RawFrame& longer, const RawFrame& shorter, int colour, double top, const Options& o) {
    const double exposures = longer.effective / shorter.effective;
    const double full = range(longer), black = longer.meanBlack(), width = pileWidth * full;
    std::vector<double> excess;
    const auto& layout = longer.layout;
    for (int y = 0; y < layout.height; ++y)
        for (int x = 0; x < layout.width; ++x) {
            if (layout.colour(y, x) != colour || longer.raw(y, x) < top - width) continue;
            const double fraction = (shorter.raw(y, x) - shorter.black(y, x)) / full;
            if (fraction >= o.low) excess.push_back(fraction * exposures * full / (top - black));
        }
    return excess.size() >= minimumPile && median(excess) > provenExcess;
}

} // namespace

void findSaturation(const FrameGroups& groups, const Options& o, Warnings& warnings) {
    std::vector<RawFrame*> all;
    for (auto* group : groups) for (auto& frame : *group) all.push_back(&frame);
    for (auto* frame : all) frame->ceiling.fill(frame->white);
    if (o.saturation == "metadata") return;
    if (o.saturation != "auto") {
        const float level = float(number(o.saturation));
        for (auto* frame : all) {
            if (level <= frame->meanBlack() || level > frame->white)
                throw std::runtime_error("--saturation must lie between the black and white levels");
            frame->ceiling.fill(level);
        }
        return;
    }
    std::vector<std::array<Top, 3>> tops;
    for (const auto* frame : all) tops.push_back(findTops(*frame, o));
    std::vector<double> done;
    for (const auto* first : all) {
        const double iso = first->metadata.iso;
        if (std::find(done.begin(), done.end(), iso) != done.end()) continue;
        done.push_back(iso);
        std::string found;
        for (int c = 0; c < 3; ++c) {
            const double width = pileWidth * range(*first);
            double top = 0;
            for (size_t k = 0; k < all.size(); ++k)
                if (all[k]->metadata.iso == iso) top = std::max(top, tops[k][size_t(c)].value);
            // Values up to the white level: the metadata is right.
            if (top >= first->white - width) continue;
            std::vector<const RawFrame*> piled;
            for (size_t k = 0; k < all.size(); ++k)
                if (all[k]->metadata.iso == iso && tops[k][size_t(c)].pile && tops[k][size_t(c)].value >= top - width)
                    piled.push_back(all[k]);
            bool proven = false;
            for (const auto* a : piled)
                for (const auto* b : piled) proven |= b->effective > distinctExposure * a->effective;
            for (const auto* longer : piled)
                for (const auto* shorter : all)
                    if (!proven && longer->effective > distinctExposure * shorter->effective)
                        proven = provesClipping(*longer, *shorter, c, top, o);
            if (!proven) continue;
            for (auto* frame : all)
                if (frame->metadata.iso == iso) frame->ceiling[size_t(c)] = float(top - width);
            std::ostringstream text;
            text << (found.empty() ? "" : ", ") << "RGB"[c] << " at " << top;
            found += text.str();
        }
        if (found.empty()) continue;
        std::ostringstream message;
        message << "the sensor saturates below its stated white level " << first->white << " at ISO " << iso
                << " (" << found << "); treating those sites as clipped (--saturation metadata keeps them)";
        warnings.push_back(message.str());
    }
}

} // namespace rawfuse
