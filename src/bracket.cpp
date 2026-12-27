#include "pipeline.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <iomanip>
#include <limits>
#include <sstream>

namespace rawfuse {
namespace {

constexpr size_t minimumRatioSamples = 2000;
// A shutter label is off by rounding, and by a delay that weighs more the shorter the time.
constexpr double maximumCorrectionEv = 0.25, maximumDelay = 1e-4;
// Shutter curve: rows are compared in bands, down to where shot noise is a few
// percent, and a band's ratio is trusted to `bandError` (moving scene, flare).
constexpr int shutterBands = 24;
constexpr size_t minimumBandSamples = 300;
constexpr double shutterLow = 0.004, bandError = 0.015;
constexpr std::array<double, 3> usualShutter{5e-4, 3e-4, 3e-4};  // Seconds
constexpr double longestShutterError = 2e-3, leastExposure = 0.1;

} // namespace

// Odd strides visit every Bayer phase while bounding the work per frame pair.
int strideFor(const Layout& layout, double budget) {
    int stride = 1;
    while (double(layout.size()) / (double(stride) * stride) > budget && stride < 15) stride += 2;
    return stride;
}

// Exposure ratio of frame b (longer) to a from sites both measure well.
//
// Taking every such site biases the median once the scene moves: a site bright
// in b clips and drops out, while one dark in b stays, so the ratio reads low.
// The selection must therefore not depend on which of the two readings is high.
// With d = ln(xb/xa) and q = ln(xa·xb)/2, exchanging the two scene brightnesses
// flips d about the true log ratio and leaves q alone. The range limits allow
// d only up to 2·min(q − ln low, ln high − q), so departures below the ratio
// are cut at the same distance as those above it. Likewise a site is left out
// when a's own neighbourhood would clip in b, as b's clipped neighbourhood
// leaves it out. Both cuts are centred on the ratio, which is found by iteration.
std::vector<RatioSite> ratioSites(const RawFrame& a, const RawFrame& b, const Options& o, int stride,
                                  double low) {
    const auto& layout = a.layout;
    std::vector<std::vector<RatioSite>> rows(size_t((layout.height + stride - 1) / stride));
    parallelRows(int(rows.size()), o.threads, [&](int r) {
        const int y = r * stride;
        // What the shutter adds to this row's ratio, beyond the frames' own.
        const double uneven = std::log(b.exposureAt(y) / b.effective * a.effective / a.exposureAt(y));
        for (int x = 0; x < layout.width; x += stride) {
            const size_t i = layout.index(y, x);
            const auto sa = sample(a, y, x, i, o);
            if (sa.state != SampleState::usable || sa.extra != 0 || sa.fraction < low) continue;
            const auto sb = sample(b, y, x, i, o);
            if (sb.state != SampleState::usable || sb.extra != 0 || sb.fraction <= 0) continue;
            float brightest = sa.fraction;
            for (int v = std::max(0, y - o.clipDilate); v <= std::min(layout.height - 1, y + o.clipDilate); ++v)
                for (int u = std::max(0, x - o.clipDilate); u <= std::min(layout.width - 1, x + o.clipDilate); ++u) {
                    const auto s = sample(a, v, u, layout.index(v, u), o);
                    if (s.state != SampleState::missing) brightest = std::max(brightest, s.fraction);
                }
            const double la = std::log(double(sa.fraction)), lb = std::log(double(sb.fraction));
            rows[size_t(r)].push_back({float((la + lb) / 2), float(lb - la - uneven), std::log(brightest), y,
                                        uint8_t(layout.colour(y, x))});
        }
    });
    std::vector<RatioSite> result;
    for (const auto& row : rows) result.insert(result.end(), row.begin(), row.end());
    return result;
}

RatioRange ratioRange(const RawFrame& b, const Options& o, double low) {
    double high = 1, clip = 1;
    for (int c = 0; c < 3; ++c) {
        const double saturation = b.saturation(c, b.meanBlack());
        high = std::min(high, b.linear(c, o.high * saturation));
        clip = std::min(clip, b.linear(c, saturation - o.clipMargin));
    }
    return {std::log(low), std::log(high), std::log(clip)};
}

RatioFit balancedRatio(const std::vector<RatioSite>& sites, double start, const RatioRange& range, size_t minimum) {
    // Sites with little room around the ratio say nothing about it.
    double ratio = start;
    size_t count = 0, comparable = 0;
    std::vector<double> kept;
    for (int pass = 0; pass < 30; ++pass) {
        const double room = std::min(0.25, (range.high - range.low - ratio) / 2);
        kept.clear();
        comparable = 0;
        if (!(room > 0)) return {start};
        for (const auto& s : sites) {
            const double reach = 2 * std::min(s.q - range.low, range.high - s.q) - ratio;
            if (reach < room || s.brightest + ratio >= range.clip) continue;
            ++comparable;
            if (std::abs(s.d - ratio) <= reach) kept.push_back(s.d);
        }
        count = kept.size();
        if (count < minimum) break;
        const double next = median(kept);
        const bool settled = std::abs(next - ratio) < 1e-5;
        ratio = next;
        if (settled) break;
    }
    return {ratio, count, 2 * count > comparable};
}

double robustVariance(std::vector<double> values) {
    auto copy = values;
    const double centre = median(copy);
    for (auto& v : copy) v = std::abs(v - centre);
    double sigma = 1.4826 * median(copy);
    if (!(sigma > 0)) {
        double sum = 0;
        for (double v : values) sum += (v - centre) * (v - centre);
        sigma = std::sqrt(sum / double(values.size()));
    }
    double variance = sigma * sigma;
    for (int pass = 0; pass < 3 && variance > 0; ++pass) {
        const double limit = 16 * variance;
        double sum = 0, mean = 0;
        size_t count = 0;
        for (double v : values)
            if ((v - centre) * (v - centre) <= limit) { mean += v; ++count; }
        if (count < 2) break;
        mean /= double(count);
        for (double v : values)
            if ((v - centre) * (v - centre) <= limit) sum += (v - mean) * (v - mean);
        variance = sum / double(count - 1);
    }
    return variance;
}

namespace {

double fullScale(const RawFrame& frame) {
    double black = 0;
    for (float value : frame.blackPattern) black += value;
    return frame.white - black / double(frame.blackPattern.size());
}

double opticalBlackRead(const RawFrame& frame) {
    if (!(frame.opticalBlackSigma > 0)) return 0;
    const double sigma = frame.opticalBlackSigma / fullScale(frame);
    return sigma * sigma;
}

struct NoiseRow {
    double iso, x, r, variance, readA, readB;
    size_t samples;
};

constexpr int tileSize = 8;
constexpr size_t minimumTileSamples = 48, minimumTiles = 50, minimumCellTiles = 20;
constexpr double percentile = 0.1;

double lowPercentile(std::vector<double> values) {
    auto it = values.begin() + std::ptrdiff_t(percentile * double(values.size() - 1));
    std::nth_element(values.begin(), it, values.end());
    return *it;
}

// The 10th percentile of n-sample variances of Gaussian noise, relative to the
// true variance (Wilson–Hilferty approximation to the chi-squared quantile).
double percentileBias(double samples) {
    const double k = samples - 1, z = -1.2816;
    return std::pow(1 - 2 / (9 * k) + z * std::sqrt(2 / (9 * k)), 3);
}

void fitLeastSquares(const std::vector<NoiseRow>& rows, NoiseFit& fit) {
    if (rows.size() < 4) return;
    // Relative weights: each point has a similar fractional uncertainty.
    double aa = 0, ab = 0, bb = 0, av = 0, bv = 0;
    for (const auto& row : rows) {
        const double w = 1 / (row.variance * row.variance);
        const double a = row.x * (1 + row.r), b = 1 + row.r * row.r;
        aa += w * a * a; ab += w * a * b; bb += w * b * b;
        av += w * a * row.variance; bv += w * b * row.variance;
    }
    const double det = aa * bb - ab * ab;
    double shot = det > 0 ? (av * bb - bv * ab) / det : 0;
    double read = det > 0 ? (aa * bv - ab * av) / det : 0;
    if (!(read > 0)) {
        read = 0;
        shot = av / aa;
    }
    fit.shot = shot;
    fit.read = std::max(read, shot * 1e-4);
    fit.bins = rows.size();
}

std::string format(double value) {
    std::ostringstream text;
    text << std::setprecision(3) << value;
    return text.str();
}

std::vector<ExposureStep> measureSteps(const std::vector<RawFrame>&, const std::string& group,
                                       const Options&, Warnings&);

double seconds(const RawFrame& f) { return f.metadata.seconds * f.effective / f.exifEffective; }
double rowPosition(double row, const Layout& layout) { return 2 * row / std::max(1, layout.height - 1) - 1; }
// Exposure of a row relative to the middle one's.
double shutterFactor(const ShutterCurve& curve, double y, double seconds) {
    return std::max(leastExposure, 1 + curve.at(y) / seconds);
}

// Ratio of one pair of frames within one band of rows.
struct Band {
    size_t step;
    double y, ratio, a, b;  // ln ratio; shutter times of the two frames
};

// Robust misfit of the bands after the best ratio per step; `centres` receives those ratios.
double misfit(const std::vector<Band>& bands, const ShutterCurve& curve, std::vector<double>& centres) {
    auto residual = [&](const Band& m) {
        return m.ratio - std::log(shutterFactor(curve, m.y, m.b) / shutterFactor(curve, m.y, m.a));
    };
    std::vector<std::vector<double>> values(centres.size());
    for (const auto& m : bands) values[m.step].push_back(residual(m));
    for (size_t k = 0; k < centres.size(); ++k) if (!values[k].empty()) centres[k] = median(values[k]);
    double sum = 0;
    for (const auto& m : bands) sum += std::min(9.0, std::pow((residual(m) - centres[m.step]) / bandError, 2));
    return sum;
}

// A focal-plane shutter need not open every row for the same time: with an
// electronic first curtain the second, mechanical one travels at another speed
// and is seen from the lens's exit pupil, so the first and last rows can differ
// by half a millisecond. That is nothing at 1/20 s and most of the light at
// 1/4000 s. The error is one curve in time for all frames, so frames of
// different shutter times tell it from anything in the scene, which changes
// their ratio by the same factor at any speed.
ShutterCurve measureShutter(const std::vector<RawFrame>& frames, const Options& o) {
    ShutterCurve curve;
    if (frames.size() < 2 || frames.front().layout.height < 4 * shutterBands) return curve;
    const auto& layout = frames.front().layout;
    std::vector<std::vector<std::vector<RatioSite>>> sites(frames.size() - 1);
    for (size_t k = 0; k + 1 < frames.size(); ++k) {
        // Where the shorter time is long, no shutter error shows.
        if (frames[k].metadata.seconds > longestShutterError / bandError / 2) continue;
        sites[k].resize(shutterBands);
        for (const auto& s : ratioSites(frames[k], frames[k + 1], o, strideFor(layout, 1'500'000), shutterLow))
            sites[k][size_t(s.row) * shutterBands / size_t(layout.height)].push_back(s);
    }
    std::vector<double> centres(frames.size() - 1);
    for (size_t k = 0; k < centres.size(); ++k) centres[k] = std::log(frames[k + 1].effective / frames[k].effective);
    std::vector<Band> bands;
    double before = 0, after = 0;
    // Shutter times at the middle row from the ratios found so far, scaled as measureExposures
    // scales the frames: labels are rounded, which matters once the error is most of the time.
    auto times = [&] {
        std::vector<double> t(frames.size(), 1);
        double sum = 0;
        for (size_t k = 0; k < frames.size(); ++k) {
            if (k) t[k] = t[k - 1] * std::exp(centres[k - 1]) * seconds(frames[k]) / seconds(frames[k - 1]) *
                          frames[k - 1].effective / frames[k].effective;
            sum += std::log(seconds(frames[k]) / t[k]);
        }
        for (double& v : t) v *= std::exp(sum / double(frames.size()));
        return t;
    };
    // The rows whose ratio is far from the frames' own only join once the curve
    // found from the others predicts them.
    for (int pass = 0; pass < 6; ++pass) {
        bands.clear();
        const auto time = times();
        for (size_t k = 0; k < sites.size(); ++k) {
            const auto range = ratioRange(frames[k + 1], o, shutterLow);
            for (size_t n = 0; n < sites[k].size(); ++n) {
                if (sites[k][n].size() < minimumBandSamples) continue;
                const double y = rowPosition((double(n) + 0.5) * layout.height / shutterBands, layout);
                const double a = time[k], b = time[k + 1];
                const double start = centres[k] + std::log(shutterFactor(curve, y, b) / shutterFactor(curve, y, a));
                const auto fit = balancedRatio(sites[k][n], start, range, minimumBandSamples);
                if (fit.count >= minimumBandSamples && fit.agreed) bands.push_back({k, y, fit.ratio, a, b});
            }
        }
        if (bands.size() < 8) return {};
        ShutterCurve next = curve;
        next.first = 1;
        next.last = -1;
        for (const auto& m : bands) {
            next.first = std::min(next.first, m.y);
            next.last = std::max(next.last, m.y);
        }
        for (int step = 0; step < 20; ++step) {
            misfit(bands, next, centres);
            // Weighted least squares for a change of the three coefficients.
            std::array<std::array<double, 4>, 3> n{};
            for (int i = 0; i < 3; ++i) {
                n[i][i] = 1 / (usualShutter[i] * usualShutter[i]);
                n[i][3] = -next.c[i] * n[i][i];
            }
            for (const auto& m : bands) {
                const double fa = shutterFactor(next, m.y, m.a), fb = shutterFactor(next, m.y, m.b);
                const double r = (m.ratio - std::log(fb / fa) - centres[m.step]) / bandError;
                const double weight = 1 / (1 + r * r / 4);
                const double slope = (1 / (fb * m.b) - 1 / (fa * m.a)) / bandError;
                const double y = std::clamp(m.y, next.first, next.last);
                const std::array<double, 3> basis{slope * y, slope * y * y, slope * y * y * y};
                for (int i = 0; i < 3; ++i) {
                    for (int j = 0; j < 3; ++j) n[i][j] += weight * basis[i] * basis[j];
                    n[i][3] += weight * basis[i] * r;
                }
            }
            for (int i = 0; i < 3; ++i)  // The matrix is positive definite
                for (int k = 0; k < 3; ++k) {
                    if (k == i) continue;
                    const double f = n[k][i] / n[i][i];
                    for (int j = i; j < 4; ++j) n[k][j] -= f * n[i][j];
                }
            double change = 0;
            for (int i = 0; i < 3; ++i) {
                const double d = n[i][3] / n[i][i];
                next.c[i] += d;
                change = std::max(change, std::abs(d));
            }
            if (change < 1e-8) break;
        }
        std::vector<double> even = centres;
        before = misfit(bands, {}, even);
        after = misfit(bands, next, centres);
        next.bands = bands.size();
        const bool settled = pass && std::abs(next.at(-1) - curve.at(-1)) < 2e-6 && std::abs(next.at(1) - curve.at(1)) < 2e-6;
        curve = next;
        if (settled) break;
    }
    double largest = 0;
    for (int i = 0; i <= 20; ++i) largest = std::max(largest, std::abs(curve.at(i / 10.0 - 1)));
    // Used when it clearly explains the rows, matters to the shortest frame, was
    // seen over most of the height and is no longer than a curtain can be off.
    curve.applied = before - after > 25 && after < 0.7 * before && curve.last - curve.first > 1.2 &&
                    largest < longestShutterError && largest > 0.007 * seconds(frames.front());
    return curve;
}

void setShutter(std::vector<RawFrame>& frames, const ShutterCurve& curve) {
    for (auto& frame : frames) {
        frame.shutter = nullptr;
        if (!curve.applied) continue;
        auto rows = std::make_shared<std::vector<float>>(size_t(frame.layout.height));
        for (int y = 0; y < frame.layout.height; ++y)
            (*rows)[size_t(y)] = float(shutterFactor(curve, rowPosition(y, frame.layout), seconds(frame)));
        frame.shutter = rows;
    }
}

} // namespace

ExposureFit measureExposures(const FrameGroups& groups, const Options& o, Warnings& warnings) {
    ExposureFit fit;
    auto& result = fit.steps;
    result.resize(groups.size());
    fit.shutter.resize(groups.size());
    for (auto* group : groups) {
        setShutter(*group, {});
        for (auto& frame : *group) frame.response = nullptr;
    }
    const bool given = o.response != "auto" && o.response != "linear";
    if (given) fit.responses = readResponse(groups, o, warnings);
    if (o.exposures != "measured") return fit;
    auto measureShutters = [&] {
        for (size_t g = 0; g < groups.size(); ++g) {
            setShutter(*groups[g], {});
            fit.shutter[g] = measureShutter(*groups[g], o);
        }
        // A bracket too dark or too short to show the curve takes another's: it is
        // the same camera and, within one capture, the same shutter.
        for (size_t g = 0; g < groups.size(); ++g)
            for (size_t d = 0; d < groups.size() && !fit.shutter[g].applied; ++d)
                if (fit.shutter[d].applied && fit.shutter[d].borrowedFrom.empty()) {
                    fit.shutter[g] = fit.shutter[d];
                    fit.shutter[g].borrowedFrom = o.groups[d].name;
                }
        for (size_t g = 0; g < groups.size(); ++g) setShutter(*groups[g], fit.shutter[g]);
    };
    measureShutters();
    if (o.response == "auto") {
        fit.responses = measureResponse(groups, o);
        // Bright rows read high on a sensor that is not linear, which the shutter's curve took up.
        if (std::any_of(fit.responses.begin(), fit.responses.end(), [](const auto& r) { return bool(r.response); }))
            measureShutters();
    }
    for (size_t g = 0; g < groups.size(); ++g) {
        result[g] = measureSteps(*groups[g], o.groups[g].name, o, warnings);
    }
    // Shutter error is a property of the camera at each setting, so a step that
    // cannot be measured takes the correction measured for the same pair of
    // settings in another group, typically a plain bracket for an ND bracket.
    for (size_t g = 0; g < groups.size(); ++g) {
        size_t unmeasured = 0;
        for (auto& step : result[g]) {
            if (step.applied) continue;
            for (size_t d = 0; d < groups.size() && step.borrowedFrom.empty(); ++d)
                for (const auto& donor : result[d])
                    if (d != g && donor.applied && donor.borrowedFrom.empty() &&
                        donor.fromSeconds == step.fromSeconds && donor.toSeconds == step.toSeconds &&
                        std::abs(donor.exifRatio / step.exifRatio - 1) < 1e-6) {
                        step.ratio = step.exifRatio * donor.measuredRatio / donor.exifRatio;
                        step.borrowedFrom = o.groups[d].name;
                        break;
                    }
            unmeasured += step.borrowedFrom.empty();
        }
        auto& frames = *groups[g];
        std::vector<double> chain(frames.size(), 1);
        for (size_t k = 1; k < frames.size(); ++k) chain[k] = chain[k - 1] * result[g][k - 1].ratio;
        // Keep the EXIF geometric mean so the absolute scale follows the metadata.
        double logExif = 0, logChain = 0;
        for (size_t k = 0; k < frames.size(); ++k) {
            logExif += std::log(frames[k].exifEffective);
            logChain += std::log(chain[k]);
        }
        const double anchor = std::exp((logExif - logChain) / double(frames.size()));
        for (size_t k = 0; k < frames.size(); ++k) frames[k].effective = chain[k] * anchor;
        if (unmeasured)
            warnings.push_back(o.groups[g].name + ": " + std::to_string(unmeasured) + " of " +
                               std::to_string(result[g].size()) + " exposure steps could not be measured; "
                               "using EXIF ratios for them");
    }
    // The factors were set for the EXIF times.
    for (size_t g = 0; g < groups.size(); ++g) setShutter(*groups[g], fit.shutter[g]);
    return fit;
}

namespace {

std::vector<ExposureStep> measureSteps(const std::vector<RawFrame>& frames, const std::string& group,
                                       const Options& o, Warnings& warnings) {
    std::vector<ExposureStep> steps;
    for (size_t k = 0; k + 1 < frames.size(); ++k) {
        const auto& a = frames[k];
        const auto& b = frames[k + 1];
        ExposureStep step;
        step.from = a.inputIndex + 1;
        step.to = b.inputIndex + 1;
        step.exifRatio = b.effective / a.effective;
        step.fromSeconds = a.metadata.seconds;
        step.toSeconds = b.metadata.seconds;
        step.ratio = step.exifRatio;
        // Both readings well above the noise and below the nonlinear top of the range.
        const double minimum = std::max(0.03, o.low);
        const int stride = strideFor(a.layout, 1'500'000);
        const double start = std::log(step.exifRatio);
        auto measure = [&](int step, double low) {
            return balancedRatio(ratioSites(a, b, o, step, low), start, ratioRange(b, o, low), minimumRatioSamples);
        };
        auto measured = measure(stride, minimum);
        // Short frames of a bright scene can overlap only near highlights.
        if (measured.count < minimumRatioSamples && stride > 1)
            measured = measure(1, minimum);
        // Very short frames hold little above the usual minimum; many dimmer sites still settle a median.
        if (measured.count < minimumRatioSamples && shutterLow < minimum)
            measured = measure(stride, shutterLow);
        step.samples = measured.count;
        if (step.samples >= minimumRatioSamples && !measured.agreed) {
            warnings.push_back(group + ": most sites of " + a.path.filename().string() + " and " +
                               b.path.filename().string() + " disagree about their exposure ratio (motion, "
                               "flickering light, an occluder or flare). Not measuring it");
        } else if (step.samples >= minimumRatioSamples) {
            step.measuredRatio = std::exp(measured.ratio);
            const double correction = std::log2(step.measuredRatio / step.exifRatio);
            const double limit = maximumCorrectionEv + std::log2(1 + maximumDelay / step.fromSeconds);
            if (step.measuredRatio > 0 && std::abs(correction) <= limit) {
                step.ratio = step.measuredRatio;
                step.applied = true;
            } else {
                std::ostringstream message;
                message << group << ": measured exposure ratio of " << a.path.filename().string() << " to "
                        << b.path.filename().string() << " differs from EXIF by " << std::fixed
                        << std::setprecision(2) << correction << " EV, more than a shutter error; "
                        << "the frames likely disagree (motion, an occluder or flare). Not using it";
                warnings.push_back(message.str());
            }
        }
        steps.push_back(step);
    }
    return steps;
}

} // namespace

std::vector<NoiseFit> assignNoise(const FrameGroups& groups, const Options& o, Warnings& warnings) {
    std::vector<RawFrame*> pending;
    for (auto* group : groups)
        for (auto& frame : *group) {
            const auto& profile = o.noiseOverride.empty() ? frame.metadata.noise : o.noiseOverride;
            if (profile.empty()) {
                pending.push_back(&frame);
                continue;
            }
            if (profile.size() != 2 && profile.size() != 6)
                throw std::runtime_error(frame.path.string() + ": expected one or three NoiseProfile pairs");
            for (size_t c = 0; c < 3; ++c) {
                const size_t index = profile.size() == 6 ? 2 * c : 0;
                frame.noise[c] = {profile[index], profile[index + 1]};
                if (frame.noise[c].shot < 0 || frame.noise[c].read < 0 ||
                    (frame.noise[c].shot == 0 && frame.noise[c].read == 0))
                    throw std::runtime_error("noise coefficients must be nonnegative and include a positive term");
            }
            frame.noiseSource = o.noiseOverride.empty() ? "dng" : "custom";
        }
    if (pending.empty()) return {};

    // Temporal differences of neighbouring frames cancel the scene: with
    // r = E_b / E_a, var(x_b − r·x_a) = S·x_b·(1 + r) + O_b + r²·O_a.
    // Motion, misregistration and texture only add variance, so the estimates
    // use a low percentile of small-tile variances, corrected for its sampling bias.
    std::vector<NoiseRow> tiles;
    std::vector<size_t> pairOf;
    size_t pairs = 0;
    const double lowest = 1e-3;
    for (auto* group : groups) {
        for (size_t k = 0; k + 1 < group->size(); ++k) {
            const auto& a = (*group)[k];
            const auto& b = (*group)[k + 1];
            if (a.metadata.iso != b.metadata.iso || !a.noiseSource.empty() || !b.noiseSource.empty())
                continue;
            const auto& layout = a.layout;
            const int stride = strideFor(layout, 1'500'000);
            const int span = tileSize * stride;
            std::vector<double> difference;
            for (int top = 0; top < layout.height; top += span) {
                const int middle = std::min(top + span / 2, layout.height - 1);
                const double r = b.exposureAt(middle) / a.exposureAt(middle);
                for (int left = 0; left < layout.width; left += span) {
                    difference.clear();
                    double level = 0;
                    for (int y = top; y < std::min(top + span, layout.height); y += stride)
                        for (int x = left; x < std::min(left + span, layout.width); x += stride) {
                            const size_t i = layout.index(y, x);
                            const auto sa = sample(a, y, x, i, o), sb = sample(b, y, x, i, o);
                            if (sa.state != SampleState::usable || sb.state != SampleState::usable ||
                                sa.extra != 0 || sb.extra != 0)
                                continue;
                            difference.push_back(sb.fraction - r * sa.fraction);
                            level += sb.fraction;
                        }
                    if (difference.size() < minimumTileSamples) continue;
                    level /= double(difference.size());
                    if (level < lowest) continue;
                    tiles.push_back({a.metadata.iso, level, r, robustVariance(difference),
                                     opticalBlackRead(a), opticalBlackRead(b), difference.size()});
                    pairOf.push_back(pairs);
                }
            }
            ++pairs;
        }
    }

    std::vector<NoiseFit> fits;
    std::vector<double> isos;
    for (const auto& tile : tiles)
        if (std::find(isos.begin(), isos.end(), tile.iso) == isos.end()) isos.push_back(tile.iso);
    for (const double iso : isos) {
        std::vector<size_t> subset;
        for (size_t t = 0; t < tiles.size(); ++t) if (tiles[t].iso == iso) subset.push_back(t);
        NoiseFit fit{iso};
        const bool known = std::all_of(subset.begin(), subset.end(), [&](size_t t) {
            return tiles[t].readA > 0 && tiles[t].readB > 0;
        });
        auto readOf = [&](const NoiseRow& tile) { return tile.readB + tile.r * tile.r * tile.readA; };
        if (known) {
            // Read noise from optical black; S from shot-dominated tiles.
            auto shotOf = [&](const NoiseRow& tile) {
                return (tile.variance - readOf(tile)) / (tile.x * (1 + tile.r));
            };
            auto estimate = [&](auto keep) {
                std::vector<double> values;
                double samples = 0;
                for (size_t t : subset)
                    if (keep(tiles[t])) {
                        values.push_back(shotOf(tiles[t]));
                        samples += double(tiles[t].samples);
                    }
                if (values.size() < minimumTiles) return std::make_pair(0.0, size_t(0));
                return std::make_pair(lowPercentile(values) / percentileBias(samples / double(values.size())),
                                      values.size());
            };
            auto first = estimate([](const NoiseRow& tile) { return tile.x >= 0.02; });
            if (first.second) {
                auto refined = estimate([&](const NoiseRow& tile) {
                    return first.first * tile.x * (1 + tile.r) >= 2 * readOf(tile);
                });
                if (!refined.second) refined = first;
                fit.shot = refined.first;
                fit.bins = refined.second;
                fit.opticalBlack = true;
                double read = 0;
                for (size_t t : subset) read += (tiles[t].readA + tiles[t].readB) / 2;
                fit.read = read / double(subset.size());
            }
        } else {
            // Per pair and level, the low-percentile variance becomes one point of a
            // weighted least-squares fit of S and O.
            constexpr int bins = 24;
            const double step = std::log(o.high / lowest) / bins;
            std::map<std::pair<size_t, int>, std::vector<size_t>> cells;
            for (size_t t : subset)
                cells[{pairOf[t], std::min(bins - 1, int(std::log(tiles[t].x / lowest) / step))}].push_back(t);
            std::vector<NoiseRow> rows;
            for (const auto& cell : cells) {
                if (cell.second.size() < minimumCellTiles) continue;
                std::vector<double> variances, levels;
                double samples = 0;
                for (size_t t : cell.second) {
                    variances.push_back(tiles[t].variance);
                    levels.push_back(tiles[t].x);
                    samples += double(tiles[t].samples);
                }
                const auto& any = tiles[cell.second.front()];
                rows.push_back({iso, median(levels), any.r,
                                lowPercentile(variances) / percentileBias(samples / double(variances.size())),
                                0, 0, cell.second.size()});
            }
            fitLeastSquares(rows, fit);
        }
        if (std::isfinite(fit.shot) && fit.shot >= 1e-8 && fit.shot <= 1e-2 &&
            std::isfinite(fit.read) && fit.read <= 1e-3)
            fits.push_back(fit);
    }

    size_t generic = 0;
    const RawFrame* firstGeneric = nullptr;
    for (auto* frame : pending) {
        const double iso = frame->metadata.iso;
        const NoiseFit* nearest = nullptr;
        for (const auto& fit : fits)
            if (!nearest || std::abs(std::log(fit.iso / iso)) < std::abs(std::log(nearest->iso / iso)))
                nearest = &fit;
        const double ob = opticalBlackRead(*frame);
        Noise noise;
        if (nearest) {
            const double scale = iso / nearest->iso;
            noise = {nearest->shot * scale, ob > 0 ? ob : nearest->read * scale};
            frame->noiseSource = "measured";
        } else {
            // Typical of current sensors at base ISO, within a few times.
            noise = {3e-5 * iso / 100, ob > 0 ? ob : 2e-8 * iso / 100};
            frame->noiseSource = "generic";
            if (!generic++) firstGeneric = frame;
        }
        frame->noise.fill(noise);
    }
    if (generic) {
        const auto& noise = firstGeneric->noise[0];
        warnings.push_back("no NoiseProfile and too little bracket overlap to measure noise for " +
                           std::to_string(generic) + " frames; using a generic profile (S=" + format(noise.shot) +
                           ", O=" + format(noise.read) + " at the first such frame's ISO)");
    }
    return fits;
}
}
