#include "pipeline.h"

#include <OpenImageIO/paramlist.h>
#include <rawtoaces/image_converter.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <iostream>
#include <sstream>
#include <stdexcept>

namespace rawfuse {
namespace {

Matrix product(const Matrix& left, const Matrix& right) {
    Matrix result{};
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c)
            for (int k = 0; k < 3; ++k) result[r][c] += left[r][k] * right[k][c];
    return result;
}

RGB product(const Matrix& m, const RGB& v) {
    RGB result{};
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c) result[r] += m[r][c] * v[c];
    return result;
}

Matrix inverse(const Matrix& m) {
    auto cofactor = [&](int r, int c) {
        const int r1 = (r + 1) % 3, r2 = (r + 2) % 3, c1 = (c + 1) % 3, c2 = (c + 2) % 3;
        return m[r1][c1] * m[r2][c2] - m[r1][c2] * m[r2][c1];
    };
    const double det = m[0][0] * cofactor(0, 0) + m[0][1] * cofactor(0, 1) + m[0][2] * cofactor(0, 2);
    if (!std::isfinite(1 / det)) throw std::runtime_error("singular colour matrix");
    Matrix result{};
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c) result[c][r] = cofactor(r, c) / det;
    return result;
}

constexpr Matrix srgbToXYZ{{{0.4124564, 0.3575761, 0.1804375},
                            {0.2126729, 0.7151522, 0.0721750},
                            {0.0193339, 0.1191920, 0.9503041}}};
// SMPTE ST 2065-1: XYZ relative to the ACES white (x 0.32168, y 0.33767) to AP0.
constexpr Matrix xyzToAP0{{{1.0498110175, 0.0, -0.0000974845},
                           {-0.4959030231, 1.3733130458, 0.0982400361},
                           {0.0, 0.0, 0.9912520182}}};
constexpr Matrix bradford{{{0.8951, 0.2664, -0.1614}, {-0.7502, 1.7135, 0.0367}, {0.0389, -0.0685, 1.0296}}};

// Bradford adaptation between two whites, as rawtoaces applies to DNGs.
Matrix adaptation(const RGB& from, const RGB& to) {
    const RGB a = product(bradford, from), b = product(bradford, to);
    Matrix scaled = bradford;
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c) scaled[r][c] *= b[r] / a[r];
    return product(inverse(bradford), scaled);
}

// rawtoaces writes informational lines and warnings straight to std::cerr.
// Collect them while it is configured so they follow --quiet and the
// fuser's warning list. configureColour runs on one thread.
class CaptureStderr {
public:
    CaptureStderr() : previous(std::cerr.rdbuf(text.rdbuf())) {}
    CaptureStderr(const CaptureStderr&) = delete;
    CaptureStderr& operator=(const CaptureStderr&) = delete;
    ~CaptureStderr() { std::cerr.rdbuf(previous); }
    std::vector<std::string> lines() const {
        std::vector<std::string> result;
        std::istringstream stream(text.str());
        for (std::string line; std::getline(stream, line);) {
            while (!line.empty() && (line.back() == ' ' || line.back() == '\r')) line.pop_back();
            if (!line.empty()) result.push_back(line);
        }
        return result;
    }

private:
    std::ostringstream text;
    std::streambuf* previous;
};

bool sensible(const RGB& wb) {
    return std::all_of(wb.begin(), wb.end(), [](double w) { return w > 0 && std::isfinite(w); });
}

// XYZ (Y = 1) of a CIE daylight ("d55", "d5500") or Planckian ("3200k") light and its
// colour temperature. Two-digit daylight names carry the 1.4388/1.4380 correction.
std::pair<RGB, double> illuminantWhite(const std::string& name) {
    double kelvin = 0;
    const bool daylight = name.front() == 'd', planckian = name.back() == 'k';
    if (daylight != planckian) {
        try { kelvin = number(daylight ? name.substr(1) : name.substr(0, name.size() - 1)); }
        catch (const std::exception&) {}
    }
    double x, y;
    if (daylight && !planckian && kelvin >= 40 && kelvin <= 250) kelvin *= 100 * 1.4387752 / 1.438;
    if (daylight && !planckian && kelvin >= 4000 && kelvin <= 25100) {
        const double t = 1000 / kelvin;
        x = kelvin <= 7000 ? 0.244063 + t * (0.09911 + t * (2.9678 - 4.6070 * t))
                           : 0.237040 + t * (0.24748 + t * (1.9018 - 2.0064 * t));
        y = -3 * x * x + 2.87 * x - 0.275;
    } else if (planckian && !daylight && kelvin >= 1667 && kelvin <= 25000) {
        // Kim et al., US patent 7024034: cubic fits to the Planckian locus.
        const double t = 1000 / kelvin;
        x = kelvin <= 4000 ? 0.179910 + t * (0.8776956 + t * (-0.2343589 - 0.2661239 * t))
                           : 0.240390 + t * (0.2226347 + t * (2.1070379 - 3.0258469 * t));
        y = kelvin <= 2222 ? -0.20219683 + x * (2.18555832 + x * (-1.34811020 - 1.1063814 * x))
          : kelvin <= 4000 ? -0.16748867 + x * (2.09137015 + x * (-1.37418593 - 0.9549476 * x))
                           : -0.37001483 + x * (3.75112997 + x * (-5.87338670 + 3.0817580 * x));
    } else throw std::runtime_error("unknown illuminant '" + name + "': use D40 to D250, 1667K to 25000K, or, for a camera "
                                    "with spectral data, a name from the rawtoaces database");
    return {{x / y, 1, (1 - x - y) / y}, kelvin};
}

// The multipliers that make a white object under the illuminant neutral, from the
// camera's colour matrices, interpolated in reciprocal temperature as the DNG
// specification does.
RGB illuminantBalance(const RawFrame& frame, const std::string& name) {
    const auto [white, kelvin] = illuminantWhite(name);
    if (frame.calibrations.empty())
        throw std::runtime_error("no spectral data or colour matrix for this camera; --wb illuminant is unavailable");
    Matrix m = frame.calibrations.front().xyzToCamera;
    if (frame.calibrations.size() > 1) {
        const auto& a = frame.calibrations[0];
        const auto& b = frame.calibrations[1];
        const double span = 1 / b.kelvin - 1 / a.kelvin;
        const double weight = span ? std::clamp((1 / kelvin - 1 / a.kelvin) / span, 0.0, 1.0) : 0;
        for (size_t r = 0; r < 3; ++r)
            for (size_t c = 0; c < 3; ++c) m[r][c] += weight * (b.xyzToCamera[r][c] - m[r][c]);
    }
    const RGB camera = product(m, white);
    const RGB wb{camera[1] / camera[0], 1, camera[1] / camera[2]};
    if (!(camera[1] > 0) || !sensible(wb)) throw std::runtime_error("the camera's colour matrix gives no white for " + name);
    return wb;
}

std::string afterPrefix(const std::string& line, const std::string& prefix) {
    return line.rfind(prefix, 0) == 0 ? line.substr(prefix.size()) : std::string();
}

} // namespace

Colour configureColour(const std::vector<RawFrame>& plain, size_t reference,
                       const Options& o, Warnings& warnings) {
    using Settings = rta::util::ImageConverter::Settings;
    using Method = Settings::MatrixMethod;
    rta::util::ImageConverter converter;
    const auto& ref = plain[reference];
    const auto& planes = ref.metadata.planeColours;
    const bool reordered = planes != std::array<int, 3>{0, 1, 2};
    // LibRaw assumes green on plane 1 and can return an identity rgb_cam for
    // other DNG plane orders, so its Adobe matrix is not trusted for them.
    if (reordered && o.matrix == "adobe")
        throw std::runtime_error("Adobe matrix mode requires RGB DNG plane order; use --matrix metadata or custom:FILE");
    // The DNG solver consumes native camera-plane matrix columns. The fuser's
    // pixels and all caller-supplied multipliers/matrices use canonical RGB.
    bool nativePlanes = reordered && (o.matrix == "metadata" || o.matrix == "auto");
    Colour result;
    bool customWB = reordered;
    // rawtoaces' spectral solver derives the white from the camera's sensitivities.
    // It serves the matrix methods that use, or do not contradict, that data.
    const bool customMatrix = o.matrix.rfind("custom:", 0) == 0;
    bool spectralWB = false;
    if (!o.illuminant.empty() && (o.matrix == "auto" || o.matrix == "spectral" || customMatrix)) {
        converter.settings.WB_method = Settings::WBMethod::Illuminant;
        converter.settings.matrix_method = Method::Spectral;
        converter.settings.illuminant = o.illuminant;
        OIIO::ParamValueList probe;
        CaptureStderr capture;
        try { spectralWB = converter.configure(ref.path.string(), probe); }
        catch (const std::exception&) {}
        if (spectralWB) {
            const auto& wb = converter.get_WB_multipliers();
            spectralWB = wb.size() == 3 && sensible({wb[0], wb[1], wb[2]});
            if (spectralWB) std::copy(wb.begin(), wb.end(), result.wb.begin());
        }
        if (!spectralWB && o.matrix == "spectral")
            throw std::runtime_error("--wb " + o.wb + ": " + (converter.last_error_message.empty() ?
                "unknown illuminant or no spectral data for this camera" : converter.last_error_message));
        if (!spectralWB) converter = rta::util::ImageConverter();
    }
    if (!o.illuminant.empty()) {
        result.wbSource = spectralWB ? "spectral" : "color_matrix";
        if (!spectralWB) result.wb = illuminantBalance(ref, o.illuminant);
        // The spectral matrix must keep the exact illuminant; custom multipliers
        // would snap it to the nearest one in rawtoaces' 500 K list.
        customWB = !spectralWB || customMatrix;
    } else if (o.wb.rfind("custom:", 0) == 0) {
        const auto values = numberList(o.wb.substr(7), 3);
        std::copy(values.begin(), values.end(), result.wb.begin());
        customWB = true;
    } else if (o.wb.rfind("frame:", 0) == 0) {
        const size_t input = size_t(number(o.wb.substr(6))) - 1;
        const auto it = std::find_if(plain.begin(), plain.end(), [&](const auto& frame) {
            return frame.inputIndex == input;
        });
        if (!it->hasWB) throw std::runtime_error("selected white balance frame has no camera multipliers");
        result.wb = it->wb;
        customWB = true;
    } else if (o.wb == "median" && plain.size() > 1) {
        std::array<std::vector<double>, 3> values;
        for (const auto& frame : plain)
            if (frame.hasWB)
                for (int c = 0; c < 3; ++c) values[c].push_back(frame.wb[c]);
        if (values[0].empty()) warnings.push_back("first group has no camera white balance; using unit multipliers");
        else for (int c = 0; c < 3; ++c) result.wb[c] = median(values[c]);
        customWB = true;
    } else {
        result.wb = ref.wb;
        if (!ref.hasWB) {
            warnings.push_back("reference frame has no camera white balance; using unit multipliers");
            customWB = true;
        }
    }
    auto setWhiteBalance = [&] {
        converter.settings.WB_method = Settings::WBMethod::Custom;
        for (int i = 0; i < 4; ++i) {
            const int channel = i == 3 ? 1 : i;
            converter.settings.custom_WB[i] = float(result.wb[nativePlanes ? planes[channel] : channel]);
        }
    };
    if (customWB) setWhiteBalance();

    if (spectralWB && !customMatrix) {
        nativePlanes = false;
    } else if (customMatrix) {
        converter.settings.matrix_method = Method::Custom;
        for (int r = 0; r < 3; ++r)
            for (int c = 0; c < 3; ++c) converter.settings.custom_matrix[r][c] = float((*o.customMatrix)[r][c]);
    } else if (o.matrix == "adobe") converter.settings.matrix_method = Method::Adobe;
    else if (o.matrix == "spectral") converter.settings.matrix_method = Method::Spectral;
    else if (o.matrix == "auto") converter.settings.matrix_method = Method::Auto;
    else converter.settings.matrix_method = Method::Metadata;

    OIIO::ParamValueList hints;
    auto configure = [&] {
        bool configured;
        std::vector<std::string> lines;
        {
            CaptureStderr capture;
            configured = converter.configure(ref.path.string(), hints);
            lines = capture.lines();
        }
        // rawtoaces looks in several default places and warns about each missing one.
        const auto& databases = converter.settings.database_directories;
        const bool found = std::any_of(databases.begin(), databases.end(),
                                       [](const auto& path) { return std::filesystem::is_directory(path); });
        for (const auto& line : lines) {
            if (found && line.rfind("Warning: Database location ", 0) == 0) continue;
            const auto fallback = afterPrefix(line, "Info: Falling back to metadata matrix method");
            if (!fallback.empty() || line == "Info: Falling back to metadata matrix method") {
                const auto start = fallback.find_first_not_of(". ");
                auto reason = start == std::string::npos ? std::string() : fallback.substr(start);
                if (reason.rfind("because ", 0) == 0) reason.erase(0, 8);
                result.fallback = reason.empty() ? "no spectral data" : reason;
            } else if (afterPrefix(line, "Info: ").empty()) {  // Informational lines are dropped
                const auto warning = afterPrefix(line, "Warning: ");
                const auto text = "rawtoaces: " + (warning.empty() ? line : warning);
                // Each configure() repeats its warnings.
                if (std::find(warnings.begin(), warnings.end(), text) == warnings.end()) warnings.push_back(text);
            }
        }
        if (!configured)
            throw std::runtime_error(converter.last_error_message.empty() ?
                                     "could not configure rawtoaces" : converter.last_error_message);
    };
    try {
        configure();
        if (nativePlanes && o.matrix == "auto" && hints.contains("rta:FoundIlluminant")) {
            // Auto selected the RGB spectral solver rather than the native-plane
            // DNG solver. Configure it again with the caller's RGB white balance.
            nativePlanes = false;
            setWhiteBalance();
            hints.clear();
            configure();
        }
        if (o.matrix == "auto") result.method = hints.contains("rta:FoundIlluminant") ? "spectral" : "metadata";
        else result.method = o.matrix.rfind("custom:", 0) == 0 ? "custom" : o.matrix;
        if (result.method == "spectral" || o.matrix == "auto") result.databases = converter.settings.database_directories;
        if (result.method == "spectral") {
            result.fallback.clear();
            result.illuminant = hints.get_string("rta:FoundIlluminant");
        }
        const auto& wb = converter.get_WB_multipliers();
        if (wb.size() >= 3 && sensible({wb[0], wb[1], wb[2]}))
            for (int c = 0; c < 3; ++c) result.wb[nativePlanes ? planes[c] : c] = wb[c];

        const auto& matrix = converter.get_transform_matrix();
        Matrix transform{};
        if (matrix.size() != 3) throw std::runtime_error("rawtoaces did not return a 3 × 3 colour matrix");
        for (int r = 0; r < 3; ++r) {
            if (matrix[r].size() != 3) throw std::runtime_error("rawtoaces did not return a 3 × 3 colour matrix");
            for (int c = 0; c < 3; ++c) transform[r][nativePlanes ? planes[c] : c] = matrix[r][c];
        }
        const auto input = hints.find("raw:ColorSpace");
        if (input != hints.end() && input->get_string() == "XYZ") {
            // Camera values become XYZ through LibRaw's matrix, without a uint16
            // develop. rgb_cam maps the camera's white to sRGB (1, 1, 1), D65. The
            // adaptation to the ACES white is computed here: rawtoaces' constant for
            // it lands 0.45% off in X, which leaves neutrals visibly tinted.
            const Matrix cameraToXYZ = product(srgbToXYZ, ref.cameraToSRGB);
            const Matrix adapt = adaptation(product(cameraToXYZ, unitWB), product(inverse(xyzToAP0), unitWB));
            transform = product(xyzToAP0, product(adapt, cameraToXYZ));
        } else if (result.method == "metadata") {
            // rawtoaces leaves the DNG matrix's overall scale as the luminance of
            // 1 / WB through ColorMatrix, so it follows the white balance and the
            // multipliers' scale. A white-balanced neutral must keep its level.
            double neutral = 0;
            for (double weight : transform[1]) neutral += weight;
            if (!(neutral > 0)) throw std::runtime_error("DNG colour matrix maps neutral to a nonpositive value");
            for (auto& row : transform)
                for (double& value : row) value /= neutral;
        }
        for (const auto& row : transform)
            for (double value : row)
                if (!std::isfinite(value)) throw std::runtime_error("rawtoaces returned a non-finite colour matrix");
        result.matrix = transform;
    } catch (const std::exception& error) {
        if (o.space == "aces" || (o.matrix != "metadata" && o.matrix != "auto"))
            throw std::runtime_error("rawtoaces colour configuration: " + std::string(error.what()));
        warnings.push_back("rawtoaces matrix unavailable in camera-space output: " + std::string(error.what()));
    }
    // Green keeps its level whatever the white balance, so the output scale does
    // not depend on it.
    const double green = result.wb[1];
    for (double& w : result.wb) w /= green;
    return result;
}
}
