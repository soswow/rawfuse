#include "explain.h"

#include <OpenEXR/ImfThreading.h>
#include <OpenImageIO/imageio.h>
#include <nlohmann/json.hpp>

#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <limits>
#include <iomanip>
#include <random>
#include <sstream>
#include <stdexcept>

namespace rawfuse {
namespace {

using Json = nlohmann::ordered_json;
using Clock = std::chrono::steady_clock;

struct Timings {
    Json values = Json::object();
    Clock::time_point started = Clock::now(), last = started;

    void mark(const char* stage) {
        const auto now = Clock::now();
        values[stage] = std::chrono::duration<double>(now - last).count();
        values["total"] = std::chrono::duration<double>(now - started).count();
        last = now;
    }
};

bool sameFile(const fs::path& a, const fs::path& b) {
    if (fs::weakly_canonical(a) == fs::weakly_canonical(b)) return true;
    std::error_code ec;
    return fs::equivalent(a, b, ec);
}

void validatePaths(const Options& o) {
    std::vector<fs::path> inputs, outputs{o.output, o.report};
    if (!o.writeCfa.empty()) outputs.push_back(o.writeCfa);
    auto addFrames = [&](const std::vector<fs::path>& frames) {
        for (const auto& path : frames) {
            if (!fs::is_regular_file(path)) throw std::runtime_error("input is not a regular file: " + path.string());
            if (std::any_of(inputs.begin(), inputs.end(), [&](const auto& input) { return sameFile(input, path); }))
                throw std::runtime_error("duplicate input frame: " + path.string());
            inputs.push_back(path);
        }
    };
    for (const auto& group : o.groups) addFrames(group.files);
    for (const auto& group : o.groups) {
        for (const auto& mask : {group.validMask, group.contributionMask, group.calibrationMask, group.driftMask})
            if (!mask.empty()) inputs.push_back(mask);
    }
    for (const auto& sidecar : {o.darkModel, o.manifest})
        if (!sidecar.empty()) inputs.push_back(sidecar);
    if (o.vignette != "none" && o.vignette != "dng") inputs.emplace_back(o.vignette);
    if (o.badPixels != "none" && o.badPixels != "dng") inputs.emplace_back(o.badPixels);
    if (o.matrix.rfind("custom:", 0) == 0) inputs.emplace_back(o.matrix.substr(7));
    for (const auto& path : {o.response, o.lateral})
        if (fs::path(path).extension() == ".json") inputs.emplace_back(path);

    for (size_t i = 0; i < outputs.size(); ++i) {
        const auto& output = outputs[i];
        for (const auto& input : inputs)
            if (sameFile(output, input)) throw std::runtime_error("output aliases input: " + output.string());
        for (size_t j = 0; j < i; ++j)
            if (sameFile(output, outputs[j])) throw std::runtime_error("output paths must be distinct");
        const auto status = fs::symlink_status(output);
        if (fs::exists(status) && !(o.force && fs::is_regular_file(status))) {
            throw std::runtime_error("output already exists: " + output.string() +
                                     (fs::is_regular_file(status) ? " (use --force)" : ""));
        }
        if (!fs::is_directory(fs::absolute(output).parent_path()))
            throw std::runtime_error("output directory does not exist: " + output.parent_path().string());
    }
}

class StagedFile {
public:
    explicit StagedFile(fs::path target) : target(fs::absolute(std::move(target))) {
        std::random_device random;
        for (int i = 0; i < 32; ++i) {
            directory = this->target.parent_path() / (".rawfuse-" + std::to_string(random()));
            if (fs::create_directory(directory)) return;
        }
        throw std::runtime_error("could not reserve a temporary output directory");
    }

    StagedFile(const StagedFile&) = delete;
    StagedFile& operator=(const StagedFile&) = delete;

    ~StagedFile() {
        std::error_code ignored;
        fs::remove_all(directory, ignored);
    }

    fs::path path() const { return directory / "output"; }

    // Hard links publish atomically. exFAT and some network drives have none; there
    // the file is moved instead.
    void publish(bool force) {
        const auto status = fs::symlink_status(target);
        std::error_code error;
        if (force && fs::is_regular_file(status)) {
            fs::create_hard_link(target, directory / "previous", error);
            if (error) fs::rename(target, directory / "previous");
            state = State::replaced; // Before the rename, so that a failure restores the previous file.
            fs::rename(path(), target);
            return;
        }
        fs::create_hard_link(path(), target, error); // Refuses a concurrent writer's file.
        if (!error) {
            state = State::linked;
            return;
        }
        std::FILE* reserved = std::fopen(target.c_str(), "wx"); // So does "x".
        if (!reserved)
            throw fs::filesystem_error("could not create the output", target, {errno, std::generic_category()});
        std::fclose(reserved);
        state = State::moved;
        fs::rename(path(), target);
    }

    void rollback() {
        if (state == State::replaced) fs::rename(directory / "previous", target);
        else if (state == State::moved || (state == State::linked && sameFile(path(), target))) fs::remove(target);
    }

private:
    enum class State { staged, linked, moved, replaced };
    fs::path target, directory;
    State state = State::staged;
};

// run() configures library-wide thread pools; restore the caller's settings.
class ThreadSettings {
public:
    explicit ThreadSettings(unsigned threads) : exr(OPENEXR_IMF_NAMESPACE::globalThreadCount()) {
        hasOIIO = OIIO::getattribute("threads", oiio);
        OPENEXR_IMF_NAMESPACE::setGlobalThreadCount(int(threads));
        OIIO::attribute("threads", int(threads));
    }
    ThreadSettings(const ThreadSettings&) = delete;
    ThreadSettings& operator=(const ThreadSettings&) = delete;
    ~ThreadSettings() {
        OPENEXR_IMF_NAMESPACE::setGlobalThreadCount(exr);
        if (hasOIIO) OIIO::attribute("threads", oiio);
    }

private:
    int exr, oiio = 0;
    bool hasOIIO = false;
};

Json rgbReport(const RGB& rgb) { return {{"R", rgb[0]}, {"G", rgb[1]}, {"B", rgb[2]}}; }

Json noiseReport(const RawFrame& f) {
    if (f.noise[0].shot == f.noise[1].shot && f.noise[0].shot == f.noise[2].shot &&
        f.noise[0].read == f.noise[1].read && f.noise[0].read == f.noise[2].read)
        return {{"source", f.noiseSource}, {"S", f.noise[0].shot}, {"O", f.noise[0].read}};
    return {{"source", f.noiseSource}, {"planes", {
        {"R", {{"S", f.noise[0].shot}, {"O", f.noise[0].read}}},
        {"G", {{"S", f.noise[1].shot}, {"O", f.noise[1].read}}},
        {"B", {{"S", f.noise[2].shot}, {"O", f.noise[2].read}}}}}};
}

Json optionalNumber(double value) { return std::isfinite(value) && value > 0 ? Json(value) : Json(nullptr); }

Json inputReport(const RawFrame& f, const char* role) {
    const auto& m = f.metadata;
    return {{"path", f.path.string()}, {"role", role}, {"index", f.inputIndex + 1},
            {"exposure_time", m.exposure}, {"seconds", m.seconds}, {"iso", m.iso},
            {"f_number", m.aperture}, {"exif_effective_exposure", f.exifEffective},
            {"effective_exposure", f.effective},
            {"exposure_correction_ev", std::log2(f.effective / f.exifEffective)},
            {"as_shot_neutral", m.neutral ? Json(*m.neutral) : Json(nullptr)},
            {"image_description", m.description}, {"xmp", m.xmp}, {"capture_date", m.captureDate},
            {"capture_utc", f.captureTimestamp ? Json(f.captureTimestamp) : Json(nullptr)},
            {"capture_time_source", f.captureTimeSource.empty() ? Json(nullptr) : Json(f.captureTimeSource)},
            {"baseline_exposure", m.baseline}, {"noise_profile", noiseReport(f)},
            {"optical_black_sigma_dn", optionalNumber(f.opticalBlackSigma)},
            {"black_level", f.blackPattern}, {"white_level", f.white}, {"saturation_level", f.ceiling},
            {"hot_sites", {{"kept", f.hotKept}, {"missing", f.hotMissing}, {"model_rejected", f.hotRejected}}}};
}

Json stepsReport(const std::vector<ExposureStep>& steps) {
    Json result = Json::array();
    for (const auto& step : steps)
        result.push_back({{"from", step.from}, {"to", step.to}, {"exif_ratio", step.exifRatio},
                          {"measured_ratio", optionalNumber(step.measuredRatio)}, {"samples", step.samples},
                          {"ratio", step.ratio}, {"applied", step.applied},
                          {"borrowed_from", step.borrowedFrom.empty() ? Json(nullptr) : Json(step.borrowedFrom)}});
    return result;
}

// Times are how much longer a row is open than the middle one; EV are what that
// does to the shortest frame.
Json shutterReport(const ShutterCurve& curve, const std::vector<RawFrame>& frames) {
    if (!curve.bands) return nullptr;
    const auto& shortest = frames.front();
    const int last = shortest.layout.height - 1;
    return {{"applied", curve.applied}, {"first_row_seconds", curve.at(-1)}, {"last_row_seconds", curve.at(1)},
            {"coefficients_seconds", curve.c}, {"row_bands", curve.bands},
            {"shortest_frame_ev", {std::log2(shortest.exposureAt(0) / shortest.effective),
                                   std::log2(shortest.exposureAt(last) / shortest.effective)}},
            {"borrowed_from", curve.borrowedFrom.empty() ? Json(nullptr) : Json(curve.borrowedFrom)}};
}

// How much each colour reads above a linear sensor, at readings given as a fraction of the range.
Json responseReport(const std::vector<ResponseFit>& fits) {
    Json result = Json::array();
    for (const auto& fit : fits) {
        Json entry{{"iso", fit.iso}, {"applied", bool(fit.response)}, {"steps", fit.steps}, {"points", fit.points},
                   {"uncertainty", optionalNumber(fit.uncertainty)}};
        if (fit.response) {
            std::vector<double> readings;
            std::array<std::vector<double>, 3> excess;
            for (int k = 0; k < Response::nodes; ++k) {
                readings.push_back(Response::top * std::exp2(-0.5 * (Response::nodes - 1 - k)));
                for (int c = 0; c < 3; ++c) excess[size_t(c)].push_back(std::expm1(fit.response->error(c, readings.back())));
            }
            entry["readings"] = readings;
            entry["excess"] = {{"R", excess[0]}, {"G", excess[1]}, {"B", excess[2]}};
        }
        result.push_back(std::move(entry));
    }
    return result;
}

double edgeShift(const LateralCurve& curve) { return curve.at({0, curve.reach})[1] - curve.offset[1]; }

// `edge_sites`: how far beyond green the colour lies at the farthest radius measured.
Json lateralReport(const LateralFit& fit, const Options& o) {
    Json lenses = Json::array();
    for (const auto& lens : fit.lenses) {
        Json colours = Json::object();
        for (size_t c : {size_t(0), size_t(2)}) {
            const auto& curve = lens.curves[c];
            colours[std::string(1, "RGB"[c])] = {
                {"applied", curve.applied}, {"radial", curve.radial}, {"offset", curve.offset}, {"reach", curve.reach},
                {"edge_sites", edgeShift(curve)}, {"tiles", curve.tiles}, {"median_before", curve.before},
                {"median_after", curve.after}, {"uncertainty", curve.uncertainty},
                {"smear", {{"applied", curve.smeared}, {"sites", curve.smearSites}, {"misfit_before", curve.smearBefore},
                           {"misfit_after", curve.smearAfter}, {"along", LateralCurve::along}, {"rings", LateralCurve::rings},
                           {"shares", curve.smear}}}};
        }
        lenses.push_back({{"top", lens.top}, {"left", lens.left}, {"height", lens.height}, {"width", lens.width},
                          {"colours", std::move(colours)}});
    }
    return {{"method", o.lateral}, {"applied", fit.applied()}, {"lenses", std::move(lenses)}};
}

Json noiseFitsReport(const std::vector<NoiseFit>& fits) {
    Json result = Json::array();
    for (const auto& fit : fits)
        result.push_back({{"iso", fit.iso}, {"S", fit.shot}, {"O", fit.read}, {"fit_points", fit.bins},
                          {"read_noise", fit.opticalBlack ? "optical_black" : "bracket"}});
    return result;
}

Json whiteBalanceSpread(const std::vector<RawFrame>& frames, Warnings& warnings) {
    RGB low{}, high{}, spread{};
    low.fill(std::numeric_limits<double>::infinity());
    for (const auto& frame : frames) {
        if (!frame.hasWB) continue;
        for (int i = 0; i < 3; ++i) {
            low[i] = std::min(low[i], frame.wb[i]);
            high[i] = std::max(high[i], frame.wb[i]);
        }
    }
    if (!std::isfinite(low[0])) return nullptr;
    for (int i = 0; i < 3; ++i) spread[i] = std::log2(high[i] / low[i]);
    if (*std::max_element(spread.begin(), spread.end()) > 0.05)
        warnings.push_back("AsShotNeutral varies across the first group's frames; applying one white balance after fusion");
    return {{"min", rgbReport(low)}, {"max", rgbReport(high)}, {"ev", rgbReport(spread)}};
}

Json darkReport(const DarkFit& fit) {
    auto optional = [](const std::optional<double>& value) { return value ? Json(*value) : Json(nullptr); };
    return {{"method", fit.method}, {"offset_scale", optional(fit.offsetScale)},
            {"rate_scale", optional(fit.rateScale)}, {"relative_scatter", optional(fit.relativeScatter)},
            {"relative_uncertainty", fit.uncertainty}, {"sites", fit.sites}, {"observations", fit.observations}};
}

Json calibrationReport(const NDResult& nd, bool manual, const InputGroup& group) {
    Json blocks = Json::array(), flagged = Json::array();
    for (const auto& block : nd.blocks) {
        blocks.push_back({{"row", block.row}, {"col", block.col}, {"ev", rgbReport(block.ev)},
                          {"samples", block.samples}});
        if (block.flagged) flagged.push_back({{"row", block.row}, {"col", block.col}});
    }
    return {{"method", manual ? "manual" : "auto"}, {"ev", rgbReport(nd.ev)},
            {"measured_ev", rgbReport(nd.measured)}, {"mad_ev", rgbReport(nd.mad)},
            {"samples", {{"R", nd.samples[0]}, {"G", nd.samples[1]}, {"B", nd.samples[2]}}},
            {"sites", {{"R", nd.sites[0]}, {"G", nd.sites[1]}, {"B", nd.sites[2]}}},
            {"blocks_flagged", std::move(flagged)}, {"blocks", std::move(blocks)},
            {"scene_drift_ev", nd.sceneDrift ? Json(*nd.sceneDrift) : Json(nullptr)},
            {"scene_drift_samples", nd.sceneDriftSamples},
            {"calibration_mask", group.calibrationMask.string()}, {"drift_mask", group.driftMask.string()}};
}

// Offsets are reported in camera RGB at the output exposure scale.
Json matchReport(const std::optional<OffsetMatch>& match, double scale) {
    if (!match) return nullptr;
    const RGB median{match->median[0] * scale, match->median[1] * scale, match->median[2] * scale};
    return {{"status", match->status}, {"overlap_samples", match->samples}, {"known_cells", match->knownCells},
            {"anchored", {{"R", match->anchored[0]}, {"G", match->anchored[1]}, {"B", match->anchored[2]}}},
            {"corrected_sites", match->corrected}, {"unresolved_sites", match->unresolved},
            {"uncertain_sites", match->uncertain},
            {"median_offset", rgbReport(median)}, {"median_share", rgbReport(match->share)}};
}

Json mergeCounts(const MergeResult& merge) {
    std::array<size_t, 7> counts{};
    size_t unsupported = 0, adjacent = 0, outside = 0, rebuilt = 0;
    for (const auto& site : merge.sites) {
        for (int bit = 0; bit < 6; ++bit) counts[bit] += (site.flags >> bit) & 1;
        unsupported += !site.frames;
        adjacent += (site.flags & adjacentClipFallback) != 0;
        outside += (site.flags & uncovered) != 0;
        rebuilt += (site.flags & reconstructed) != 0;
    }
    const double size = double(merge.sites.size());
    return {{"lower_bound_fraction", counts[0] / size}, {"from_nd_fraction", counts[1] / size},
            {"moving_fraction", counts[2] / size}, {"filled_fraction", counts[3] / size},
            {"missing_fraction", counts[4] / size}, {"inconsistent_fraction", counts[5] / size},
            {"shadow_fraction", merge.shadow / size}, {"unsupported_fraction", unsupported / size},
            {"adjacent_clip_fallback_fraction", adjacent / size},
            {"uncovered_fraction", outside / size}, {"reconstructed_fraction", rebuilt / size}};
}

std::string grouped(size_t n) {
    auto text = std::to_string(n);
    for (int i = int(text.size()) - 3; i > 0; i -= 3) text.insert(size_t(i), ",");
    return text;
}

std::string fixed(double value, int digits) {
    std::ostringstream text;
    text << std::fixed << std::setprecision(digits) << value;
    return text.str();
}

std::string seconds(double value) {
    if (value >= 0.3) return fixed(value, value >= 10 ? 0 : 1) + " s";
    std::ostringstream text;
    text << "1/" << std::setprecision(4) << 1 / value << " s";
    return text.str();
}

std::string evText(const RGB& ev) {
    if (ev[0] == ev[1] && ev[1] == ev[2]) return fixed(ev[1], 2) + " EV";
    return "R " + fixed(ev[0], 2) + " G " + fixed(ev[1], 2) + " B " + fixed(ev[2], 2) + " EV";
}

std::string percent(double fraction) {
    if (fraction == 0) return "0%";
    return fixed(100 * fraction, fraction < 0.001 ? 4 : fraction < 0.01 ? 3 : 1) + "%";
}

// Progress and outcome lines on stderr; --quiet keeps only warnings and errors.
// -v adds per-frame and per-stage detail; -q overrides it.
struct Status {
    static void checkCancelled() {
        if (cancelled) throw std::runtime_error("cancelled");
    }
    const Options& o;
    void operator()(const std::string& line) const {
        checkCancelled();
        done(line);
    }
    // For the time after publishing, when it is too late to cancel.
    void done(const std::string& line) const {
        if (!o.quiet) std::cerr << "rawfuse: " << line << '\n';
    }
    void detail(const std::string& line) const {
        checkCancelled();
        if (o.verbose && !o.quiet) std::cerr << "rawfuse: " << line << '\n';
    }
};

void reportBrackets(const Status& status, const FrameGroups& frames, const Preparation& preparation,
                    const Options& o) {
    for (size_t g = 0; g < frames.size(); ++g) {
        const auto& group = *frames[g];
        std::ostringstream line;
        line << o.groups[g].name << ": " << group.size() << (group.size() == 1 ? " frame" : " frames");
        if (group.size() > 1)
            line << ", " << seconds(group.front().metadata.seconds) << " to " << seconds(group.back().metadata.seconds);
        else line << ", " << seconds(group.front().metadata.seconds);
        const auto& steps = preparation.exposures.steps[g];
        if (o.exposures == "exif") line << "; EXIF exposures";
        else if (!steps.empty()) {
            size_t measured = 0, borrowed = 0;
            double largest = 0;
            for (const auto& step : steps) {
                measured += step.applied;
                borrowed += !step.applied && !step.borrowedFrom.empty();
                largest = std::max(largest, std::abs(std::log2(step.ratio / step.exifRatio)));
            }
            line << "; exposure steps measured " << measured << " of " << steps.size();
            if (borrowed) line << ", " << borrowed << " borrowed";
            if (steps.size() > measured + borrowed) line << ", " << steps.size() - measured - borrowed << " EXIF";
            line << " (largest correction " << fixed(largest, 2) << " EV)";
        }
        status(line.str());
        if (const auto& shutter = preparation.exposures.shutter[g]; shutter.applied) {
            const auto& shortest = group.front();
            const int last = shortest.layout.height - 1;
            std::ostringstream curve;
            curve << o.groups[g].name << ": the shutter exposes the image unevenly, the first row by "
                  << fixed(std::log2(shortest.exposureAt(0) / shortest.effective), 2) << " EV and the last by "
                  << fixed(std::log2(shortest.exposureAt(last) / shortest.effective), 2) << " EV at "
                  << seconds(shortest.metadata.seconds) << "; corrected in every frame"
                  << (shutter.borrowedFrom.empty() ? "" : " as measured in " + shutter.borrowedFrom);
            status(curve.str());
        }
    }
    for (const auto& fit : preparation.exposures.responses) {
        if (!fit.response) {
            if (fit.uncertainty > 0)
                status("the frames do not show the sensor's response reliably; taking it as linear");
            continue;
        }
        std::ostringstream curve;
        curve << "the sensor is not quite linear: at 70% of its range";
        if (preparation.exposures.responses.size() > 1) curve << " and ISO " << fit.iso;
        for (int c = 0; c < 3; ++c)
            curve << (c ? ", " : " ") << "RGB"[c] << ' ' << std::showpos
                  << fixed(100 * std::expm1(fit.response->error(c, 0.7)), 1) << std::noshowpos << '%';
        status(curve.str() + " against its lower levels; corrected in every frame");
    }
    const auto& noise = frames.front()->front();
    std::ostringstream line;
    line << "noise: ";
    if (noise.noiseSource == "dng") line << "DNG NoiseProfile";
    else if (noise.noiseSource == "custom") line << "--noise";
    else if (noise.noiseSource == "generic") line << "generic estimate (nothing to measure)";
    else {
        line << "measured from frame pairs";
        for (const auto& fit : preparation.noiseFits)
            line << "; ISO " << fixed(fit.iso, 0) << " shot " << std::setprecision(2) << fit.shot
                 << ", read " << fit.read << (fit.opticalBlack ? " (optical black)" : "");
    }
    status(line.str());
}

std::string frameName(const FrameAlignment& a, const Options& o) {
    return o.groups[a.group].name + " #" + std::to_string(a.input + 1);
}

// --align apply: frames whose motion was estimated read the mosaic through it.
// Exposure ratios are measured again through the fields; the noise fit keeps
// its unaligned pairs, since interpolation would shrink their differences.
size_t applyAlignment(const Alignment& alignment, const FrameGroups& frames, const Options& o,
                      Preparation& preparation, Warnings& warnings) {
    size_t applied = 0;
    for (const auto& a : alignment.frames) {
        if (!a.aligned || a.reference || a.field.dy.empty()) continue;
        (*frames[a.group])[a.frame].motion = std::make_shared<const MotionField>(a.field);
        ++applied;
    }
    if (applied && o.exposures == "measured") {
        for (auto* group : frames)
            for (auto& frame : *group) frame.effective = frame.exifEffective;
        Warnings again;
        preparation.exposures = measureExposures(frames, o, again);
        for (auto& w : again)
            if (std::find(warnings.begin(), warnings.end(), w) == warnings.end()) warnings.push_back(w);
        for (auto* group : frames)
            std::stable_sort(group->begin(), group->end(),
                             [](const auto& a, const auto& b) { return a.effective < b.effective; });
    }
    return applied;
}

Json alignmentReport(const Alignment& alignment, const Options& o) {
    if (alignment.frames.empty()) return nullptr;
    const bool apply = o.align == "apply";
    Json list = Json::array();
    for (const auto& a : alignment.frames) {
        Json entry{{"group", o.groups[a.group].name}, {"input", a.input + 1},
                   {"reference", a.reference}, {"aligned", a.aligned}, {"coverage", a.coverage},
                   {"applied", apply && a.aligned && !a.reference}};
        // An unconstrained estimate is reported for diagnosis but not used.
        if (a.unconstrained && !a.inherited) entry["unconstrained"] = true;
        if ((a.aligned || a.unconstrained) && !a.reference) {
            const auto& parent = alignment.frames[a.alignedTo];
            entry[a.inherited ? "inherited_from" : "aligned_to"] = {
                {"group", o.groups[parent.group].name}, {"input", parent.input + 1}};
            entry["shift"] = {{"rows", a.shift[0]}, {"cols", a.shift[1]}};
            if (a.inherited) entry["own_tiles"] = a.ownTiles;
            entry["shift_uncertainty"] = a.uncertainty;
            entry["median_shift"] = a.medianShift;
            entry["max_shift"] = a.maxShift;
            if (!a.inherited) {
                entry["overlap"] = a.overlap;
                entry["gain_ev"] = a.gainEv;
                entry["residual_scale"] = a.residualScale;
                entry["model_rms"] = a.modelRms;
                entry["roll_mrad"] = a.roll;
            }
            entry["tiles"] = {{"rows", a.field.tileRows}, {"cols", a.field.tileCols},
                              {"size", a.field.tileSites}, {"inliers", a.inlierTiles},
                              {"dy", a.field.dy}, {"dx", a.field.dx}, {"measured", a.field.measured},
                              {"scene", a.field.scene}};
        }
        list.push_back(std::move(entry));
    }
    return {{"method", "tile-translation"}, {"applied", apply}, {"frames", std::move(list)}};
}

void reportAlignment(const Status& status, const Alignment& alignment, const FrameGroups& frames,
                     const Options& o, size_t applied, Warnings& warnings) {
    const auto root = std::find_if(alignment.frames.begin(), alignment.frames.end(),
                                   [](const auto& a) { return a.reference; });
    if (root == alignment.frames.end()) return;
    size_t moved = 0;
    for (size_t g = 0; g < frames.size(); ++g) {
        const FrameAlignment* largest = nullptr;
        size_t measured = 0, inherited = 0, unaligned = 0;
        for (const auto& a : alignment.frames) {
            if (a.group != g || a.reference) continue;
            if (!a.aligned) {
                ++unaligned;
                continue;
            }
            a.inherited ? ++inherited : ++measured;
            moved += std::hypot(a.shift[0], a.shift[1]) > 0.5;
            if (!largest || std::hypot(a.shift[0], a.shift[1]) > std::hypot(largest->shift[0], largest->shift[1]))
                largest = &a;
        }
        if (!largest) {
            if (unaligned)
                status(o.groups[g].name + ": motion unconstrained on all " + std::to_string(unaligned) +
                       " frames (too few consistent tiles)");
            continue;
        }
        std::ostringstream line;
        line << o.groups[g].name << ": motion against " << frameName(*root, o) << " measured on "
             << measured << (measured == 1 ? " frame" : " frames");
        if (inherited) line << " (" << inherited << " more take a neighbour's)";
        if (unaligned) line << ", " << unaligned << " unconstrained";
        line << "; largest shift " << fixed(std::hypot(largest->shift[0], largest->shift[1]), 2)
             << " px (" << frameName(*largest, o) << ": rows " << fixed(largest->shift[0], 2)
             << ", cols " << fixed(largest->shift[1], 2) << ")";
        status(line.str());
    }
    (void)frames;
    if (o.align == "apply")
        status("alignment: the merge reads " + std::to_string(applied) +
               (applied == 1 ? " frame" : " frames") + " through their motion fields");
    else if (moved)
        warnings.push_back(std::to_string(moved) + (moved == 1 ? " frame is" : " frames are") +
                           " shifted by more than 0.5 px; --align apply compensates it in the merge");
}

void reportLateral(const Status& status, const LateralFit& fit, const Options& o) {
    if (!fit.applied()) {
        if (o.lateral == "auto") status.detail("no chromatic aberration found that a lens curve describes; colours stay as they are");
        return;
    }
    for (size_t n = 0; n < fit.lenses.size(); ++n) {
        const auto& lens = fit.lenses[n];
        std::ostringstream line;
        line << "chromatic aberration";
        if (fit.lenses.size() > 1) line << ", lens " << n + 1 << " of " << fit.lenses.size();
        if (!lens.applied()) {
            status(line.str() + ": no lens curve describes it; its colours stay as they are");
            continue;
        }
        line << ": the lens puts";
        const char* join = " ";
        double reach = 0;
        std::string smeared;
        for (size_t c : {size_t(0), size_t(2)}) {
            const auto& curve = lens.curves[c];
            if (!curve.applied) continue;
            const double shift = edgeShift(curve);
            const std::string name = c ? "blue" : "red";
            line << join << name << ' ' << fixed(std::abs(shift), 2) << " px too far " << (shift < 0 ? "in" : "out");
            join = " and ";
            reach = std::max(reach, curve.reach);
            if (curve.smeared) smeared += (smeared.empty() ? "" : " and ") + name;
        }
        line << " at " << fixed(reach * std::hypot(lens.height, lens.width) / 2, 0) << " px from its centre"
             << (smeared.empty() ? "" : " and smears " + smeared) << "; corrected"
             << (o.lateral == "auto" ? "" : " as measured in " + o.lateral);
        status(line.str());
    }
}

void reportComposition(const Status& status, const std::vector<GroupResult>& results, double scale,
                       const Options& o) {
    for (size_t g = 0; g < results.size(); ++g) {
        const auto& spec = o.groups[g];
        const auto& result = results[g];
        if (result.calibration) {
            const auto& nd = *result.calibration;
            std::ostringstream line;
            line << spec.name << ": " << (spec.ev ? "ev " + evText(nd.ev) + " (manual), checked against "
                                                 : "ev " + evText(nd.ev) + " measured against ")
                 << spec.calibrationReference << " on " << grouped(nd.sites[0]) << "/" << grouped(nd.sites[1])
                 << "/" << grouped(nd.sites[2]) << " R/G/B sites";
            if (spec.ev) line << " (measured " << evText(nd.measured) << ")";
            if (nd.sceneDrift) line << "; scene drift " << fixed(*nd.sceneDrift, 2) << " EV";
            status(line.str());
        } else if (spec.ev) status(spec.name + ": ev " + evText(*spec.ev) + " (manual, unchecked)");
        std::ostringstream line;
        line << spec.name << ": supplies " << grouped(result.measuredSites) << " sites";
        if (result.boundSites) line << " and " << grouped(result.boundSites) << " clipped lower bounds";
        if (!g) line << " (reference)";
        else line << (spec.contributionMask.empty() ? " (fills gaps)" : " (replaces inside its contribution mask, fills elsewhere)");
        status(line.str());
        if (result.match) {
            const auto& m = *result.match;
            std::ostringstream match;
            match << spec.name << ": ";
            if (m.status == "no_sites") match << "offset match: the group inserted no sites, nothing to correct";
            else if (m.status == "no_overlap") {
                std::string colours;
                for (int c = 0; c < 3; ++c)
                    if (!m.anchored[c]) colours += std::string(colours.empty() ? "" : ", ") + "RGB"[c];
                match << "offset match: no precise overlap with earlier groups in " << colours << "; "
                      << grouped(m.unresolved) << " inserted sites not corrected";
            } else {
                match << "offset matched to earlier groups from " << grouped(m.samples)
                      << " overlap sites; subtracted a median " << std::setprecision(3) << m.median[1] * scale
                      << " (G, camera RGB at output scale), " << fixed(100 * m.share[1], 0) << "% of its signal, at "
                      << grouped(m.corrected) << " sites";
                if (m.uncertain) match << " (at " << grouped(m.uncertain)
                                       << " it is nearly all of the signal, so their colour is uncertain)";
            }
            status(match.str());
        }
    }
}

void fuse(Options o, Warnings& warnings) {
    Timings time;
    const Status status{o};
    validatePaths(o);
    ThreadSettings threads(o.threads);
    std::vector<std::vector<RawFrame>> storage(o.groups.size());
    FrameGroups frames;
    for (auto& group : storage) frames.push_back(&group);
    const auto& plain = storage.front();
    std::optional<Sidecars> sidecars;
    size_t differing = 0;
    auto read = [&](const std::vector<fs::path>& files, std::vector<RawFrame>& frames) {
        for (const auto& file : files) {
            status.detail("reading " + file.string());
            auto frame = readRaw(file, warnings);
            frame.inputIndex = frames.size();
            if (o.fNumber > 0 && !(frame.metadata.aperture > 0)) frame.metadata.aperture = o.fNumber;
            // The camera's gravity sensor may change its mind within a bracket.
            const auto& first = sidecars ? plain.front() : frame;
            differing += frame.recorded.flip != first.recorded.flip;
            if (o.orientation == "auto") frame.orientation = first.recorded;
            frames.push_back(std::move(frame));
            if (sidecars) continue;
            const auto& f = frames.back();
            const auto size = f.orientation.upright(f.layout);
            for (auto& p : o.explain) {
                if (p.row >= size.height || p.col >= size.width)
                    throw std::runtime_error("--explain pixel is outside the " + std::to_string(size.height) +
                                             " x " + std::to_string(size.width) + " (rows x columns) image");
                p = f.orientation.toSensor(p, f.layout);
            }
            // Fail on a bad sidecar before decoding the remaining frames.
            sidecars = loadSidecars(o, f);
        }
    };
    for (size_t g = 0; g < o.groups.size(); ++g) read(o.groups[g].files, storage[g]);
    if (differing && o.orientation == "auto")
        warnings.push_back(std::to_string(differing) + (differing == 1 ? " frame records" : " frames record") + " another camera orientation than the first; "
                           "the output is turned as the first one says");
    const bool luminance = o.normalize == "luminance" || o.luminanceConstant;
    // validateFrames fills missing apertures, using f/1 if the whole bracket lacks one.
    const bool apertureKnown = std::any_of(plain.begin(), plain.end(), [](const auto& f) {
        return std::isfinite(f.metadata.aperture) && f.metadata.aperture > 0;
    });
    if (luminance && !apertureKnown)
        throw std::runtime_error("luminance needs an aperture, and the first group's frames record none; pass --f-number N");
    const double referenceAperture = validateFrames(frames, warnings);
    auto byExposure = [](const auto& a, const auto& b) { return a.effective < b.effective; };
    for (auto* group : frames) std::stable_sort(group->begin(), group->end(), byExposure);
    time.mark("decode");
    {
        size_t count = 0;
        for (const auto* group : frames) count += group->size();
        const auto& first = plain.front();
        status("read " + std::to_string(count) + " frames in " + std::to_string(frames.size()) +
               (frames.size() == 1 ? " group" : " groups") + " from " + first.make + " " + first.model + " (" +
               std::to_string(first.layout.width) + "x" + std::to_string(first.layout.height) + " " +
               first.layout.pattern() + ")" + (first.orientation.any() ? ", output turned upright" : ""));
    }

    auto preparation = prepareFrames(frames, *sidecars, o, warnings);
    time.mark("prepare");
    reportBrackets(status, frames, preparation, o);
    Alignment alignment;
    if (o.align != "off" && (frames.size() > 1 || plain.size() > 1)) {
        alignment = estimateAlignment(frames, findReference(plain, o), o, warnings);
        const size_t applied = o.align == "apply" ?
            applyAlignment(alignment, frames, o, preparation, warnings) : 0;
        time.mark("align");
        reportAlignment(status, alignment, frames, o, applied, warnings);
    }
    const bool splat = o.demosaic == "splat";
    // The reference frame's flat field. Interpolated reads (moved frames, the
    // full-colour merge) scale each site by its own gain.
    FlatField field;
    const auto gains = std::make_shared<const std::vector<float>>(siteGains(plain[findReference(plain, o)], o, field));
    if (!gains->empty() && (splat || o.align == "apply"))
        for (auto* group : frames)
            for (auto& frame : *group) frame.gains = gains;
    status.detail(splat ? "merging every colour at each pixel" : "merging Bayer samples");
    std::vector<PixelTrace> traces;
    for (const auto& p : o.explain) {
        traces.emplace_back();
        traces.back().at = p;
    }
    auto composition = mergeGroups(frames, *sidecars, o, warnings, traces);
    auto merge = std::move(composition.mosaic);
    auto sources = std::move(composition.sources);
    const auto groupResults = std::move(composition.groups);
    const size_t blendedSites = composition.blendedSites;
    time.mark("merge");
    double sum = 0;
    for (const auto& frame : plain) sum += std::log(frame.effective);
    // A rate of 1 saturates in 1 s at ISO 100. With the ISO 12232 saturation-based
    // speed, S = 78 / H, and H = 0.65 L t / N² on the sensor, that is a luminance of
    // 78 / (100 · 0.65) N² = 1.2 N² cd/m². Cameras rate their ISO differently, so a
    // measured constant replaces the nominal one.
    const double perRate = o.luminanceConstant.value_or(1.2) * referenceAperture * referenceAperture;
    // Like the luminance, a brightness measured on a chart holds for other exposures and apertures.
    const double scale = o.brightness ? *o.brightness * referenceAperture * referenceAperture :
        o.normalize == "none" ? 1 : o.normalize == "luminance" ? perRate : std::exp(sum / plain.size());
    const std::optional<double> whiteLuminance = luminance ? std::optional<double>(perRate / scale) : std::nullopt;
    if (luminance && !o.luminanceConstant)
        warnings.push_back("luminance uses the nominal constant 1.2, which can be off by half a stop or more; "
                           "measure yours with tools/colorchecker.py and pass --luminance-constant");
    reportComposition(status, groupResults, scale, o);
    if (blendedSites) status("soft edges: " + grouped(blendedSites) + " more sites blend several groups");
    sidecars.reset();
    const auto& ref = plain[merge.reference];
    for (auto* group : frames) releaseMosaics(*group);

    const auto colour = configureColour(plain, merge.reference, o, warnings);
    const auto spread = whiteBalanceSpread(plain, warnings);
    time.mark("colour_setup");
    if (o.matrix == "auto" && !colour.method.empty())
        status("colour: --matrix auto uses the " + colour.method + " solver" +
               (colour.fallback.empty() ? "" : " (" + colour.fallback + ")") +
               (colour.illuminant.empty() ? "" : ", illuminant " + colour.illuminant));
    if (!o.illuminant.empty())
        status("colour: white is " + o.illuminant + ", from the camera's " +
               (colour.wbSource == "spectral" ? "spectral sensitivities" : "colour matrix"));
    if (o.vignette == "dng" && std::any_of(frames.begin(), frames.end(), [&](const auto* group) {
        return std::any_of(group->begin(), group->end(), [&](const auto& frame) {
            return frame.metadata.maps != ref.metadata.maps;
        });
    })) warnings.push_back("input frames carry differing GainMaps; applying the reference frame maps");
    applyFlatField(merge.sites, ref.layout, *gains, field, o);
    for (const auto& site : merge.sites)
        if (!std::isfinite(site.signal) || !std::isfinite(site.variance))
            throw std::runtime_error("merged CFA signal or variance overflows float32");
    time.mark("flat_field");

    std::unique_ptr<StagedFile> cfaFile;
    if (!o.writeCfa.empty()) {
        cfaFile = std::make_unique<StagedFile>(o.writeCfa);
        if (splat) {
            // The full-colour merge at each site's own colour.
            const auto& layout = ref.layout;
            std::vector<Site> mosaic(layout.size());
            std::vector<uint32_t> mosaicSources(sources.empty() ? 0 : layout.size());
            for (int y = 0; y < layout.height; ++y)
                for (int x = 0; x < layout.width; ++x) {
                    const size_t i = layout.index(y, x), j = i * 3 + size_t(layout.colour(y, x));
                    mosaic[i] = merge.sites[j];
                    if (!sources.empty()) mosaicSources[i] = sources[j];
                }
            writeCfa(cfaFile->path(), layout, mosaic, o, mosaicSources);
        } else writeCfa(cfaFile->path(), ref.layout, merge.sites, o, sources);
        time.mark("write_cfa");
    }
    repairSites(merge.sites, ref.layout, colour.wb, o, sources);
    const auto counts = mergeCounts(merge);  // Before red and blue sites pass flags on
    time.mark("repair");
    const auto lateral = o.lateral == "off" ? LateralFit{} : o.lateral == "auto" ?
        measureLateral(merge.sites, ref.layout, o) : readLateral(ref, o);
    reportLateral(status, lateral, o);
    const auto siteAt = [&](Point p) {
        const size_t i = ref.layout.index(p.row, p.col);
        return merge.sites[splat ? i * 3 + size_t(ref.layout.colour(p.row, p.col)) : i];
    };
    for (auto& t : traces) t.repaired = siteAt(t.at);
    correctLateral(merge.sites, ref.layout, lateral, o, sources);
    time.mark("chromatic_aberration");
    for (auto& t : traces) {
        const auto& layout = ref.layout;
        const size_t i = layout.index(t.at.row, t.at.col);
        t.planes = splat;
        t.flatGain = gains->empty() ? 1 : (*gains)[i];
        t.aligned = siteAt(t.at);
        t.fringe = lateral.at(layout.colour(t.at.row, t.at.col), t.at.row, t.at.col);
        for (int k = 0; k < 9; ++k) {
            const int y = t.at.row + k / 3 - 1, x = t.at.col + k % 3 - 1;
            const bool inside = !splat && y >= 0 && x >= 0 && y < layout.height && x < layout.width;
            t.neighbours[size_t(k)] = inside ? merge.sites[layout.index(y, x)].signal : NAN;
        }
    }
    status.detail(splat ? "converting colour" : "demosaicing and converting colour");
    auto output = render(merge.sites, ref.layout, colour, scale, o, sources);
    time.mark("render");
    const ExplainContext context{o, ref, colour, scale};
    Json explained = Json::array();
    for (auto& t : traces) {
        const size_t i = ref.layout.index(t.at.row, t.at.col);
        const auto& probe = output.probes.at(i);
        t.camera = probe.camera;
        t.edge = probe.edge;
        for (size_t c = 0; c < 3; ++c) t.output[c] = output.rgb[i * 3 + c];
        t.flags = probe.flags;
        printExplanation(std::cout, t, context);
        explained.push_back(explanationReport(t, context));
    }

    auto stats = counts;
    stats["blended_sites"] = blendedSites;
    stats["floored_fraction"] = output.flooredPixels / double(output.rgb.size() / 3);
    std::vector<Site>().swap(merge.sites);
    const auto size = ref.orientation.upright(ref.layout);
    turnUpright(output, ref.layout, ref.orientation, o.threads);
    StagedFile imageFile(o.output), reportFile(o.report);
    const bool half = writeImage(imageFile.path(), size, output, ref, colour, scale, referenceAperture, whiteLuminance, o);
    time.mark("write_exr");

    Json inputs = Json::array();
    Json groupsReport = Json::array();
    for (size_t g = 0; g < o.groups.size(); ++g) {
        const auto& spec = o.groups[g];
        const auto& result = groupResults[g];
        std::vector<Json> byInput(storage[g].size());
        for (const auto& f : storage[g]) {
            auto input = inputReport(f, spec.ev || spec.autoEV ? "attenuated" : "plain");
            input["group"] = spec.name;
            byInput[f.inputIndex] = std::move(input);
        }
        for (auto& f : byInput) inputs.push_back(std::move(f));
        groupsReport.push_back({{"name", spec.name}, {"source_id", g + 1}, {"frames", storage[g].size()},
            {"valid_mask", spec.validMask.string()}, {"contribution_mask", spec.contributionMask.string()},
            {"ev", rgbReport(result.ev)}, {"calibration_reference", spec.calibrationReference},
            {"calibration", result.calibration ?
                calibrationReport(*result.calibration, bool(spec.ev), spec) : Json(nullptr)},
            {"exposure_steps", stepsReport(preparation.exposures.steps[g])},
            {"shutter", shutterReport(preparation.exposures.shutter[g], storage[g])},
            {"measured_sites", result.measuredSites}, {"lower_bound_sites", result.boundSites},
            {"offset_match", matchReport(result.match, scale)},
            {"dark_model", o.darkModel.empty() ? Json(nullptr) : darkReport(preparation.darkFits[g])}});
    }
    const Json report{
        {"rawfuse_version", RAWFUSE_VERSION}, {"command", o.command},
        {"working_directory", fs::current_path().string()}, {"inputs", std::move(inputs)},
        {"reference_frame", ref.inputIndex + 1}, {"width", size.width}, {"height", size.height},
        {"pixel_type", half ? "half" : "float"},
        // Positions of calibration blocks, lenses, shutter bands and motion are the sensor's.
        {"orientation", {{"method", o.orientation}, {"exif", ref.orientation.exif()}, {"recorded_exif", ref.recorded.exif()},
                         {"sensor_width", ref.layout.width}, {"sensor_height", ref.layout.height}}},
        {"cfa", ref.layout.pattern()}, {"make", ref.make}, {"model", ref.model},
        {"space", o.space == "aces" ? "aces-ap0" : "camera"},
        {"white_balance", {{"method", o.wb},
            {"illuminant_source", colour.wbSource.empty() ? Json(nullptr) : Json(colour.wbSource)}, {"multipliers", colour.wb}, {"spread_across_frames", spread}}},
        {"matrix", {{"method", o.matrix},
                    {"resolved", colour.method.empty() ? Json(nullptr) : Json(colour.method)},
                    {"fallback_reason", colour.fallback.empty() ? Json(nullptr) : Json(colour.fallback)},
                    {"illuminant", colour.illuminant.empty() ? Json(nullptr) : Json(colour.illuminant)},
                    {"spectral_database", colour.databases},
                    {"values", colour.matrix ? Json(*colour.matrix) : Json(nullptr)}}},
        {"normalize", o.normalize}, {"exposure_reference", scale},
        {"white_luminance", whiteLuminance ? Json(*whiteLuminance) : Json(nullptr)}, {"reference_f_number", referenceAperture},
        {"reference_f_number_known", apertureKnown},
        {"exposures", o.exposures},
        {"response", {{"method", o.response}, {"fits", responseReport(preparation.exposures.responses)}}},
        {"chromatic_aberration", lateralReport(lateral, o)},
        {"noise_profile", noiseReport(ref)}, {"noise_fits", noiseFitsReport(preparation.noiseFits)},
        {"output_floor", o.outputFloor > 0 ? Json(o.outputFloor) : Json(nullptr)},
        {"dark_model", o.darkModel.empty() ? Json(nullptr) : Json(o.darkModel.string())},
        {"vignette", {{"source", field.source}, {"gain_maps", field.maps}, {"max_gain", rgbReport(field.maxGain)}}},
        {"groups", std::move(groupsReport)}, {"alignment", alignmentReport(alignment, o)},
        {"merge", stats},
        {"demosaic", o.demosaic},
        {"consistency", {{"method", o.consistency},
                         {"applied", checksConsistency(o)}}},
        {"edges", {{"method", splat ? "none" : o.edges}, {"pixels", output.edgePixels},
                   {"fraction", double(output.edgePixels) / ref.layout.size()}}},
        {"explain", std::move(explained)}, {"warnings", warnings}, {"timing_seconds", time.values}};
    {
        std::ofstream stream(reportFile.path(), std::ios::binary);
        stream.exceptions(std::ios::failbit | std::ios::badbit);
        stream << report.dump(2, ' ', false, Json::error_handler_t::replace) << '\n';
        stream.close();
    }

    // SIGTERM may arrive during rendering or while writing the staged files.
    Status::checkCancelled();
    try {
        if (cfaFile) cfaFile->publish(o.force);
        reportFile.publish(o.force);
        imageFile.publish(o.force);
    } catch (...) {
        imageFile.rollback();
        reportFile.rollback();
        if (cfaFile) cfaFile->rollback();
        throw;
    }
    std::ostringstream outcome;
    outcome << "result: " << percent(stats["missing_fraction"].get<double>()) << " of sites missing, "
            << percent(stats["lower_bound_fraction"].get<double>()) << " clipped lower bounds, "
            << percent(stats["moving_fraction"].get<double>()) << " motion-rejected samples, "
            << percent(stats["inconsistent_fraction"].get<double>()) << " inconsistent";
    status.done(outcome.str());
    status.done("wrote " + o.output.string() + " (" + (o.space == "aces" ? "ACES AP0" : "camera RGB") +
           (half ? ", half float" : ", 32-bit float") + ") and " +
           o.report.string() + (o.writeCfa.empty() ? "" : " and " + o.writeCfa.string()) + " in " +
           fixed(time.values["total"].get<double>(), 1) + " s" +
           (warnings.empty() ? "" : "; " + std::to_string(warnings.size()) +
                                (warnings.size() == 1 ? " warning follows" : " warnings follow")));
}

void printWarnings(const Warnings& warnings) {
    for (const auto& warning : warnings) std::cerr << "rawfuse: warning: " << warning << '\n';
}

} // namespace

std::atomic<bool> cancelled{false};

void run(const Options& o) {
    Warnings warnings;
    try {
        fuse(o, warnings);
    } catch (...) {
        // Context gathered before a failure often explains it.
        printWarnings(warnings);
        throw;
    }
    printWarnings(warnings);
}
}
