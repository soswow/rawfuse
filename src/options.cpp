#include "pipeline.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <fstream>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <unordered_map>

namespace rawfuse {

double number(const std::string& value) {
    size_t used = 0;
    double result;
    try { result = std::stod(value, &used); }
    catch (const std::exception&) { throw std::runtime_error("expected a number, got " + value); }
    if (used != value.size() || !std::isfinite(result))
        throw std::runtime_error("expected a finite number, got " + value);
    return result;
}

std::vector<double> numberList(const std::string& text, size_t expected) {
    std::vector<double> result;
    size_t start = 0;
    for (;;) {
        const size_t end = text.find(',', start);
        result.push_back(number(text.substr(start, end - start)));
        if (end == std::string::npos) break;
        start = end + 1;
    }
    if (result.size() != expected)
        throw std::runtime_error("expected " + std::to_string(expected) + " comma-separated numbers");
    return result;
}

double median(std::vector<double>& values) {
    if (values.empty()) throw std::logic_error("median of an empty set");
    auto middle = values.begin() + values.size() / 2;
    std::nth_element(values.begin(), middle, values.end());
    if (values.size() % 2) return *middle;
    return (*std::max_element(values.begin(), middle) + *middle) / 2;
}

void printHelp() {
    std::cout << R"(Usage: rawfuse [options] FRAME... -o OUT.exr

       rawfuse [options] --groups FILE -o OUT.exr

Merge Bayer raw exposures into a linear OpenEXR. Use --align apply for hand-held brackets.
  --groups FILE                       JSON manifest of brackets, masks and filters
  -o, --output PATH                   Output EXR (required)
  --report PATH                       JSON report (default: OUT.json)
  --force                             Replace existing output files
  --space aces|camera                 Output colour space (aces)
  --wb reference|median|frame:N|custom:R,G,B|illuminant:NAME  (median)
                                      Scene white: NAME is D55, 3200K or a rawtoaces illuminant
  --matrix auto|metadata|spectral|adobe|custom:FILE  (auto)
  --normalize geomean|none|luminance|custom:K  (geomean)
                                      Output scale: luminance is cd/m², and K comes from a chart
                                      photographed in the same light
  --luminance-constant C              Measured cd/m² per unit rate at f/1 (nominal 1.2)
  --f-number N                        Aperture of frames that record none (manual lenses)
  --orientation auto|sensor           Turn the output upright as the camera recorded, or keep the
                                      sensor's rows and columns (auto)
  --floor F                           Positive minimum in output units (off by default)
  --reference auto|N                  Frame number in the first group (positional order)
  --align off|report|apply            Estimate motion between frames; apply it in the merge (off)
  --no-deghost                        Disable motion rejection
  --deghost-ev EV                     Motion threshold (1)
  --bad-pixels dng|none|FILE           Defect list or DNG opcodes
  --camera-timezone +HH:MM            UTC offset of the camera clock, for dated defects
                                      when a capture has no EXIF OffsetTimeOriginal
  --dark-model CSV                    Per-site dark correction model
  --dark-model-error F                Minimum relative model uncertainty (0.10)
  --noise auto|S,O                    Normalized shot/read noise (auto: DNG profile, else measured)
  --exposures measured|exif           Relative exposures from the frames or from EXIF (measured)
  --response auto|linear|REPORT.json  Correct the sensor's response as the frames show it, take it as
                                      linear, or use what another bracket's report measured (auto)
  --saturation auto|metadata|DN       Raw level where the sensor clips, when below the stated white
                                      level (auto: found in the bracket)
  --low F --high F                    Signal range (0.0083, 0.88)
  --clip-margin F --clip-dilate N      Saturation margin and radius (0.001, 1)
  --vignette dng|none|FILE             DNG gain maps or float flat-field EXR
  --ca auto|off|REPORT.json           Colour fringes of the lens (lateral chromatic aberration): remove
                                      them as the image shows them, leave them, or use what another
                                      image's report measured (auto)
  --highlights reconstruct|neutral|bound
                                      Clipped-site estimate (reconstruct)
  --demosaic bilinear|mhc|splat       Merge then demosaic, or merge every colour at each pixel (bilinear)
  --edges ratio|linear                Steep-edge interpolation (ratio)
  --consistency auto|on|off           Drop readings a bracket contradicts where its reference clips
                                      (flicker, motion); auto: on with --align apply
  --allow-scene-drift                 Keep a manual group ev despite measured scene drift
  --write-cfa PATH                    Diagnostic mosaic EXR
  --explain ROW,COL                   Print how one pixel got its value; repeatable
  --flags                             Include flags, frame count and source channels
  --variance                          Include each colour's noise variance; doubles the size or more
  --aux                               Both --flags and --variance
  --compression zip|none              Pack the EXR, or write it faster and two or more times larger (zip)
  --threads N                         Worker limit (all logical cores)
  -v                                  Also list each frame as it is read
  -q, --quiet                         Suppress progress on stderr (keeps --explain on stdout)
  -h, --help                          Print this list and exit (use alone)
  --version                           Print the version and exit (use alone)
)";
}

static int integer(const std::string& value, int min, int max) {
    const double n = number(value);
    if (n < min || n > max || n != std::floor(n))
        throw std::runtime_error("invalid integer: " + value);
    return int(n);
}

static void oneOf(const std::string& option, const std::string& value,
                  std::initializer_list<const char*> choices) {
    if (std::none_of(choices.begin(), choices.end(), [&](const char* x) { return value == x; }))
        throw std::runtime_error("invalid " + option + ": " + value);
}

Options parseOptions(int argc, char** argv) {
    Options o;
    o.command.assign(argv + 1, argv + argc);
    o.threads = std::max(1u, std::thread::hardware_concurrency());
    const std::unordered_map<std::string, std::string Options::*> strings{
        {"--space", &Options::space}, {"--wb", &Options::wb}, {"--matrix", &Options::matrix},
        {"--normalize", &Options::normalize}, {"--bad-pixels", &Options::badPixels},
        {"--noise", &Options::noise}, {"--vignette", &Options::vignette},
        {"--highlights", &Options::highlights}, {"--demosaic", &Options::demosaic},
        {"--edges", &Options::edges}, {"--align", &Options::align}, {"--consistency", &Options::consistency},
        {"--exposures", &Options::exposures}, {"--saturation", &Options::saturation},
        {"--response", &Options::response}, {"--ca", &Options::lateral},
        {"--orientation", &Options::orientation}, {"--compression", &Options::compression}};
    const std::unordered_map<std::string, fs::path Options::*> paths{
        {"-o", &Options::output}, {"--output", &Options::output}, {"--report", &Options::report},
        {"--write-cfa", &Options::writeCfa}, {"--dark-model", &Options::darkModel},
        {"--groups", &Options::manifest}};
    const std::unordered_map<std::string, double Options::*> numbers{
        {"--deghost-ev", &Options::deghostEv}, {"--dark-model-error", &Options::darkModelError},
        {"--low", &Options::low}, {"--high", &Options::high}, {"--clip-margin", &Options::clipMargin},
        {"--floor", &Options::outputFloor}};
    bool positional = false;
    for (int i = 1; i < argc; ++i) {
        const std::string key = argv[i];
        auto argument = [&] {
            if (++i >= argc || !*argv[i]) throw std::runtime_error("missing value for " + key);
            return std::string(argv[i]);
        };
        if (positional || key.empty() || key.front() != '-') o.plain.emplace_back(key);
        else if (key == "--") positional = true;
        else if (const auto it = strings.find(key); it != strings.end()) o.*(it->second) = argument();
        else if (const auto it = paths.find(key); it != paths.end()) o.*(it->second) = argument();
        else if (const auto it = numbers.find(key); it != numbers.end()) {
            o.*(it->second) = number(argument());
            if (key == "--floor" && (o.outputFloor > std::numeric_limits<float>::max() ||
                                     !(float(o.outputFloor) > 0)))
                throw std::runtime_error("--floor requires a positive float32 value");
        }
        else if (key == "--reference") {
            const auto value = argument();
            o.reference = value == "auto" ? 0 : integer(value, 1, 65535);
        } else if (key == "--explain") {
            const auto at = numberList(argument(), 2);
            for (double v : at)
                if (v < 0 || v > 1e6 || v != std::floor(v)) throw std::runtime_error("--explain expects ROW,COL");
            o.explain.push_back({int(at[0]), int(at[1])});
        } else if (key == "--luminance-constant") {
            o.luminanceConstant = number(argument());
            if (!(*o.luminanceConstant > 0)) throw std::runtime_error("--luminance-constant must be positive");
        } else if (key == "--f-number") {
            o.fNumber = number(argument());
            if (!(o.fNumber > 0)) throw std::runtime_error("--f-number must be positive");
        } else if (key == "--threads") o.threads = unsigned(integer(argument(), 1, 1024));
        else if (key == "--clip-dilate") o.clipDilate = integer(argument(), 0, 65535);
        else if (key == "--allow-scene-drift") o.allowSceneDrift = true;
        else if (key == "--camera-timezone") {
            const auto value = argument();
            o.cameraOffset = parseUtcOffset(value);
            if (!o.cameraOffset) throw std::runtime_error("--camera-timezone expects +HH:MM or -HH:MM, got " + value);
        }
        else if (key == "--no-deghost") o.deghost = false;
        else if (key == "--aux") o.flags = o.variance = true;
        else if (key == "--flags") o.flags = true;
        else if (key == "--variance") o.variance = true;
        else if (key == "--force") o.force = true;
        else if (key == "-v") o.verbose = true;
        else if (key == "-q" || key == "--quiet") o.quiet = true;
        else throw std::runtime_error("unknown option: " + key);
    }

    if (o.quiet) o.verbose = false;  // -q wins over -v

    if (!o.manifest.empty()) {
        if (!o.plain.empty()) throw std::runtime_error("--groups takes input frames from the manifest");
        o.groups = readGroups(o.manifest);
    } else if (!o.plain.empty()) {
        // Positional frames are one unattenuated group.
        InputGroup group;
        group.name = "plain";
        group.files = std::move(o.plain);
        o.plain.clear();
        o.groups.push_back(std::move(group));
    }
    if (o.groups.empty() || o.output.empty())
        throw std::runtime_error("provide RAW frames or --groups FILE, and -o OUT.exr (see --help)");
    if (o.allowSceneDrift && std::none_of(o.groups.begin(), o.groups.end(), [](const InputGroup& g) {
        return g.ev && !g.driftMask.empty();
    })) throw std::runtime_error("--allow-scene-drift requires a group with a manual ev and a drift_mask");
    const size_t baseFrames = o.groups.front().files.size();
    if (o.groups.front().files.size() > 65535 || size_t(o.reference) > baseFrames)
        throw std::runtime_error("frame count or reference is out of range");
    if (o.report.empty()) o.report = fs::path(o.output).replace_extension(".json");
    oneOf("--space", o.space, {"aces", "camera"});
    if (o.normalize.rfind("custom:", 0) == 0) {
        o.brightness = number(o.normalize.substr(7));
        if (!(*o.brightness > 0)) throw std::runtime_error("--normalize custom: needs a positive number");
    } else oneOf("--normalize", o.normalize, {"geomean", "none", "luminance"});
    oneOf("--highlights", o.highlights, {"reconstruct", "neutral", "bound"});
    oneOf("--demosaic", o.demosaic, {"bilinear", "mhc", "splat"});
    oneOf("--orientation", o.orientation, {"auto", "sensor"});
    oneOf("--compression", o.compression, {"zip", "none"});
    oneOf("--edges", o.edges, {"ratio", "linear"});
    oneOf("--align", o.align, {"off", "report", "apply"});
    oneOf("--consistency", o.consistency, {"auto", "on", "off"});
    oneOf("--exposures", o.exposures, {"measured", "exif"});
    if (fs::path(o.response).extension() != ".json") oneOf("--response", o.response, {"auto", "linear", "REPORT.json"});
    if (fs::path(o.lateral).extension() != ".json") oneOf("--ca", o.lateral, {"auto", "off", "REPORT.json"});
    if (o.saturation != "auto" && o.saturation != "metadata") number(o.saturation);
    if (o.matrix.rfind("custom:", 0) == 0) {
        const auto path = o.matrix.substr(7);
        std::ifstream file(path);
        if (!file) throw std::runtime_error("could not open custom matrix: " + path);
        Matrix matrix{};
        for (auto& row : matrix)
            for (auto& value : row)
                if (!(file >> value) || !std::isfinite(float(value)))
                    throw std::runtime_error("custom matrix requires nine finite float32 numbers in row order");
        std::string extra;
        if (file >> extra) throw std::runtime_error("custom matrix requires exactly nine numbers");
        o.customMatrix = matrix;
    } else oneOf("--matrix", o.matrix, {"metadata", "auto", "spectral", "adobe"});
    if (o.noise != "auto") {
        o.noiseOverride = numberList(o.noise, 2);
        if (o.noiseOverride[0] < 0 || o.noiseOverride[1] < 0 ||
            (o.noiseOverride[0] == 0 && o.noiseOverride[1] == 0))
            throw std::runtime_error("--noise coefficients must be nonnegative and include a positive term");
    }
    if (o.wb.rfind("frame:", 0) == 0) integer(o.wb.substr(6), 1, int(baseFrames));
    else if (o.wb.rfind("custom:", 0) == 0) {
        for (double w : numberList(o.wb.substr(7), 3))
            if (w <= 0 || w > 1e6 || w < 1e-6) throw std::runtime_error("invalid white balance multiplier");
    } else if (o.wb.rfind("illuminant:", 0) == 0) {
        o.illuminant = o.wb.substr(11);
        std::transform(o.illuminant.begin(), o.illuminant.end(), o.illuminant.begin(),
                       [](unsigned char c) { return char(std::tolower(c)); });
        if (o.illuminant.empty()) throw std::runtime_error("--wb illuminant: needs a name such as D55 or 3200K");
    } else oneOf("--wb", o.wb, {"reference", "median"});
    if (o.space != "aces" && (o.normalize == "luminance" || o.luminanceConstant))
        throw std::runtime_error("luminance output needs --space aces");
    if (o.low < 0 || o.low >= o.high || o.high > 1 ||
        o.clipMargin < 0 || o.clipMargin >= 1 || o.darkModelError < 0 || o.deghostEv < 0)
        throw std::runtime_error("signal thresholds or uncertainty are out of range");
    return o;
}
}
