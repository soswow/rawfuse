#pragma once

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>
#include <exception>
#include <filesystem>
#include <memory>
#include <map>
#include <mutex>
#include <numeric>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace rawfuse {

namespace fs = std::filesystem;
using RGB = std::array<double, 3>;
using Matrix = std::array<RGB, 3>;
using Warnings = std::vector<std::string>;

constexpr RGB unitWB{1, 1, 1};
constexpr Matrix identity{{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}};

struct Point { int row, col; };

struct InputGroup {
    std::string name, calibrationReference;
    std::vector<fs::path> files;
    fs::path validMask, contributionMask, calibrationMask, driftMask;
    std::optional<RGB> ev;
    bool autoEV = false;
    bool matchOffset = true;  // "match": "offset" (default) or "none"
};

struct Options {
    std::vector<std::string> command;  // The arguments as given
    std::vector<fs::path> plain;  // Positional frames; parsed into a single group
    fs::path manifest;
    std::vector<InputGroup> groups;
    fs::path output, report, writeCfa, darkModel;
    std::string space = "aces", wb = "median", matrix = "auto";
    std::string normalize = "geomean", badPixels = "dng", noise = "auto";
    std::string exposures = "measured", saturation = "auto", response = "auto";
    std::string lateral = "auto";  // --ca
    std::optional<Matrix> customMatrix;  // Parsed --matrix custom:FILE
    std::string vignette = "dng", highlights = "reconstruct", demosaic = "bilinear";
    std::string edges = "ratio", align = "off", consistency = "auto";
    std::string orientation = "auto", compression = "zip";
    double outputFloor = 0;
    int reference = 0, clipDilate = 1;
    unsigned threads = 1;
    double deghostEv = 1, darkModelError = 0.10, low = 0.0083, high = 0.88;
    double clipMargin = 0.001;
    std::vector<double> noiseOverride;  // Parsed --noise S,O
    std::string illuminant;  // Parsed --wb illuminant:NAME, lower case
    std::optional<double> luminanceConstant;  // cd/m² per unit rate at f/1
    std::optional<double> brightness;  // Parsed --normalize custom:K, output per unit rate at f/1
    double fNumber = 0;  // For frames that record none
    std::vector<struct Point> explain;
    std::optional<int> cameraOffset;  // --camera-timezone, seconds east of UTC
    bool deghost = true, flags = false, variance = false, force = false, verbose = false, quiet = false, allowSceneDrift = false;
};

struct Rect { int top, left, bottom, right; };
struct GainMap {
    Rect area;
    int rowPitch, colPitch, rows, cols;
    double spacingV, spacingH, originV, originH;
    std::vector<float> gains;
    bool operator==(const GainMap& other) const;
};

struct Metadata {
    std::string exposure, description, xmp, captureDate;
    std::string captureOffset;  // EXIF OffsetTimeOriginal (or OffsetTime), e.g. "+10:00"
    double seconds = 0, iso = 0, aperture = 0, baseline = 0;
    std::optional<RGB> neutral;
    std::optional<Rect> activeArea;
    std::optional<std::array<int, 4>> cfa;
    std::array<int, 3> planeColours{0, 1, 2};
    std::vector<double> noise, black, white, blackRows, blackCols;
    int blackRepeatRows = 1, blackRepeatCols = 1;
    std::vector<Point> badPoints;
    std::vector<Rect> badRects;
    std::vector<GainMap> maps;
};

Metadata readDngMetadata(const fs::path&, Warnings&);

struct Layout {
    int width = 0, height = 0;
    std::array<int, 4> cfa{};
    size_t size() const { return size_t(width) * height; }
    size_t index(int row, int col) const { return size_t(row) * width + col; }
    int colour(int row, int col) const { return cfa[(row & 1) * 2 + (col & 1)]; }
    std::string pattern() const;
};

// How the camera was held: from the sensor's rows and columns to the upright
// image's. Everything is computed in sensor order; only what users see is turned.
struct Orientation {
    int flip = 0;  // As LibRaw: 4 swaps rows and columns, then 2 reverses the sensor's rows, 1 its columns
    bool any() const { return flip != 0; }
    int exif() const { return std::array<int, 8>{1, 2, 4, 3, 5, 8, 6, 7}[size_t(flip)]; }
    static std::optional<Orientation> fromExif(int value);
    // The size of the upright image. It has no Bayer pattern.
    Layout upright(const Layout& sensor) const {
        return flip & 4 ? Layout{sensor.height, sensor.width, {}} : Layout{sensor.width, sensor.height, {}};
    }
    Point toSensor(Point p, const Layout& sensor) const {
        if (flip & 4) std::swap(p.row, p.col);
        if (flip & 2) p.row = sensor.height - 1 - p.row;
        if (flip & 1) p.col = sensor.width - 1 - p.col;
        return p;
    }
    Point toUpright(Point p, const Layout& sensor) const {
        if (flip & 2) p.row = sensor.height - 1 - p.row;
        if (flip & 1) p.col = sensor.width - 1 - p.col;
        if (flip & 4) std::swap(p.row, p.col);
        return p;
    }
    // A displacement in rows and columns.
    std::array<double, 2> toUpright(std::array<double, 2> d) const {
        if (flip & 2 && d[0] != 0) d[0] = -d[0];
        if (flip & 1 && d[1] != 0) d[1] = -d[1];
        if (flip & 4) std::swap(d[0], d[1]);
        return d;
    }
};

struct Noise { double shot, read; };
enum FrameMask : uint8_t { saturated = 1, bloom = 2, excluded = 4, modeled = 8, badRect = 16, outsideValidity = 32 };
struct MotionField;
// How far the sensor's readings are from proportional to light, per colour, as
// ln(reading / linear) over ln(reading as a fraction of the range), measured
// from the frames (response.cpp).
struct Response {
    static constexpr int nodes = 12;
    static constexpr double top = 0.9, spacing = 0.34657359027997264;  // Half a stop
    std::array<std::array<double, nodes>, 3> curve{};
    std::array<double, 3> first{}, last{};  // Measured ln readings; constant beyond them
    std::array<std::vector<float>, 3> table;  // linear / reading at even steps of the reading
    static double at(const std::array<double, nodes>& curve, double level);
    double error(int colour, double reading) const;  // ln(reading / linear)
    void tabulate();
    double linear(int colour, double reading) const {
        const auto& t = table[size_t(colour)];
        const double x = std::clamp(reading, 0.0, 1.0) * double(t.size() - 1);
        const size_t i = std::min(size_t(x), t.size() - 2);
        return reading * (t[i] + (x - double(i)) * (t[i + 1] - t[i]));
    }
};
struct RawFrame {
    fs::path path;
    Layout layout;
    Orientation recorded, orientation;  // What the camera wrote, and what the output is turned by
    Metadata metadata;
    std::string make, model;
    int top = 0, left = 0, rawWidth = 0, rawHeight = 0, stride = 0;
    int blackRows = 1, blackCols = 1;
    std::vector<float> blackPattern, blackDeltaRows, blackDeltaCols;
    float white = 0;
    // Raw level at which each colour saturates (saturation.cpp): the white level,
    // or lower. Values stay scaled by the white level.
    std::array<float, 3> ceiling{};
    double effective = 0, exifEffective = 0;  // Measured (or EXIF) and EXIF-derived exposure
    // Exposure of each row relative to `effective`, where the shutter opens the
    // rows for unequal times (bracket.cpp); null when even.
    std::shared_ptr<const std::vector<float>> shutter;
    std::shared_ptr<const Response> response;  // Null when linear
    double opticalBlackSigma = 0;  // Robust DN spread of masked pixels; 0 when unavailable
    std::array<Noise, 3> noise{};
    std::string noiseSource;
    RGB wb = unitWB;
    bool dng = false, hasWB = false;
    Matrix cameraToSRGB{};
    // XYZ to camera RGB for each calibration illuminant (one for non-DNG files,
    // LibRaw's D65 matrix), with that illuminant's colour temperature.
    struct Calibration { double kelvin; Matrix xyzToCamera; };
    std::vector<Calibration> calibrations;
    size_t inputIndex = 0;
    // The recorded capture date and time, in seconds as if it were UTC, and the
    // UTC capture time once a UTC offset is known (0: unknown).
    std::optional<long long> wallClock;
    long long captureTimestamp = 0;
    std::string captureTimeSource;  // "exif_offset", "camera_timezone" or empty
    std::shared_ptr<const void> mosaicOwner;
    const uint16_t* mosaic = nullptr;
    std::vector<uint8_t> rejected;
    std::vector<std::pair<size_t, float>> dark;
    size_t hotKept = 0, hotMissing = 0, hotRejected = 0, undatedDefects = 0;
    double darkUncertainty = 0;
    // With --align apply: where this frame sees each reference site. sample()
    // then reads the frame through it; null reads the frame's own sites.
    std::shared_ptr<const MotionField> motion;
    // Per-site flat-field gains, attached when frames are interpolated (--align
    // apply or --demosaic splat): sampleAt scales each site by its own gain.
    std::shared_ptr<const std::vector<float>> gains;

    double exposureAt(int row) const { return shutter ? effective * (*shutter)[size_t(row)] : effective; }
    double linear(int colour, double reading) const { return response ? response->linear(colour, reading) : reading; }
    float meanBlack() const {
        return std::accumulate(blackPattern.begin(), blackPattern.end(), 0.0f) / float(blackPattern.size());
    }
    // The saturation level as a fraction of the range from `black` to white.
    double saturation(int colour, double black) const {
        const float level = ceiling[size_t(colour)];
        return level == white ? 1 : (level - black) / (white - black);
    }
    uint16_t raw(int row, int col) const { return mosaic[size_t(row) * stride + col]; }
    float black(int row, int col) const {
        if (blackPattern.size() == 1 && blackDeltaRows.empty() && blackDeltaCols.empty())
            return blackPattern.front();
        float value = blackPattern[size_t(row % blackRows) * blackCols + col % blackCols];
        if (!blackDeltaRows.empty()) value += blackDeltaRows[row];
        if (!blackDeltaCols.empty()) value += blackDeltaCols[col];
        return value;
    }
};

RawFrame readRaw(const fs::path&, Warnings&);
// "+HH:MM", "-HH:MM", "+HHMM", "+HH", "Z" or "UTC" as seconds east of UTC.
std::optional<int> parseUtcOffset(const std::string&);
using FrameGroups = std::vector<std::vector<RawFrame>*>;
using Mask = std::vector<uint8_t>;
double validateFrames(const FrameGroups&, Warnings&);
using DarkModel = std::map<size_t, std::array<float, 2>>;
struct DarkFit {
    std::string method = "unavailable";
    std::optional<double> offsetScale, rateScale, relativeScatter;
    double uncertainty = 0;
    size_t sites = 0, observations = 0;
};
DarkFit fitDarkModel(std::vector<RawFrame>&, const DarkModel&, const Options&);
struct BadPixel { Point site; long long since; };

// Caller-supplied files that depend on the sensor grid. They are loaded and
// validated after the first frame is decoded, before the remaining frames.
struct Sidecars {
    DarkModel darkModel;
    std::vector<BadPixel> badPixels;
    std::vector<Mask> valid, contribution, calibration, drift;  // Per input group
    std::vector<std::vector<float>> validStrength, contributionStrength;  // Of masks with grey; otherwise empty
};
Sidecars loadSidecars(const Options&, const RawFrame&);

// Relative exposures measured between neighbouring frames of one group.
struct ExposureStep {
    size_t from = 0, to = 0;  // One-based input indices within the group
    double exifRatio = 0, measuredRatio = 0, ratio = 0;  // ratio: the one used
    double fromSeconds = 0, toSeconds = 0;
    size_t samples = 0;
    bool applied = false;      // measuredRatio is used
    std::string borrowedFrom;  // Group whose measurement for the same settings is used
};
// How long a row is open beyond the middle one, the same in every frame of a
// group: seconds = c[0] y + c[1] y² + c[2] y³, with y from -1 (first row) to 1.
struct ShutterCurve {
    std::array<double, 3> c{};
    double first = -1, last = 1;  // Measured range of y; constant beyond it
    size_t bands = 0;             // Row bands behind it
    bool applied = false;
    std::string borrowedFrom;     // Group whose curve is used
    double at(double y) const {
        y = std::clamp(y, first, last);
        return y * (c[0] + y * (c[1] + y * c[2]));
    }
};
// The sensor's response at one ISO, from all groups' steps.
struct ResponseFit {
    double iso = 0;
    size_t steps = 0, points = 0;
    double uncertainty = 0;  // Of the curves in ln, from leaving out one step at a time
    std::shared_ptr<const Response> response;  // Null when not measured or too small to matter
};
struct ExposureFit {
    std::vector<ResponseFit> responses;
    std::vector<std::vector<ExposureStep>> steps;  // Per group
    std::vector<ShutterCurve> shutter;             // Per group
};
// Noise fitted from temporal differences between neighbouring frames, per ISO.
struct NoiseFit {
    double iso = 0, shot = 0, read = 0;
    size_t bins = 0;
    bool opticalBlack = false;
};
struct Preparation {
    std::vector<DarkFit> darkFits;
    ExposureFit exposures;
    std::vector<NoiseFit> noiseFits;
};
// Sets each frame's `ceiling` from the frames themselves (--saturation auto).
void findSaturation(const FrameGroups&, const Options&, Warnings&);
Preparation prepareFrames(const FrameGroups&, const Sidecars&, const Options&, Warnings&);
// bracket.cpp. Both need clipping and defect masks. measureExposures sets
// `effective` and `shutter` of exposure-sorted groups; assignNoise uses those exposures for
// its temporal differences.
ExposureFit measureExposures(const FrameGroups&, const Options&, Warnings&);

// Sites two frames both measure well: ln readings' mean and difference.
struct RatioSite { float q, d, brightest; int row; uint8_t colour; };
std::vector<RatioSite> ratioSites(const RawFrame& a, const RawFrame& b, const Options&, int stride, double low);
struct RatioFit {
    double ratio;           // ln
    size_t count = 0;       // Sites behind it
    bool agreed = false;    // Whether those are most of the sites that could be
};
// The range the sites of a pair can come from, given frame b.
struct RatioRange { double low, high, clip; };  // ln
RatioRange ratioRange(const RawFrame& b, const Options&, double low);
RatioFit balancedRatio(const std::vector<RatioSite>&, double start, const RatioRange&, size_t minimum);
int strideFor(const Layout&, double budget);
// response.cpp. Both set `response` of all frames. The first reads them with their
// `shutter`; the second takes it from the report at --response.
std::vector<ResponseFit> measureResponse(const FrameGroups&, const Options&);
std::vector<ResponseFit> readResponse(const FrameGroups&, const Options&, Warnings&);
std::vector<NoiseFit> assignNoise(const FrameGroups&, const Options&, Warnings&);

constexpr uint32_t lowerBound = 1u << 0, fromND = 1u << 1, moving = 1u << 2,
                   filled = 1u << 3, missing = 1u << 4, inconsistent = 1u << 5,
                   floored = 1u << 6, adjacentClipFallback = 1u << 7, uncovered = 1u << 8,
                   reconstructed = 1u << 9, edgeRatio = 1u << 10;
constexpr uint32_t mixedSource = 65535;
struct Site {
    float signal = 0, variance = 0;
    uint16_t flags = 0, frames = 0;
};
enum class SampleState { usable, aboveHigh, clipped, adjacentClip, missing };
struct Sample {
    SampleState state;
    // For a clipped sample: the clipping threshold, a lower bound on the signal.
    float fraction = 0, extra = 0;
    // Σw² of the sites a motion-compensated sample interpolates: the factor on
    // their shot and read noise (1 for a site read directly).
    float spread = 1;
    // Weighted spread of the interpolated sites' fractions about the sample,
    // Σw·(f − f̄)²: noise plus the scene detail the interpolation smooths over.
    float detail = 0;
};

// Each frame uses its own black and white levels; they may differ within a bracket.
// A frame with a motion field is read at the reference site's position in it,
// interpolated over the sites of the same colour (docs/ALIGNMENT.md, stage 2).
Sample sample(const RawFrame&, int row, int col, size_t index, const Options&);
// The frame at position (y, x), interpolated over the sites of the colour of
// site (row, col), which only fixes the colour lattice and may lie outside it.
// With gains attached to the frame, sites are scaled by their gain over `gain`.
Sample sampleAt(const RawFrame&, double y, double x, int row, int col, const Options&, double gain = 0);
// Per-site gains interpolated at a pixel for a colour, with the bilinear
// demosaic's taps: the gain a full-colour site carries.
double latticeGain(const std::vector<float>& gains, const Layout&, int row, int col, int colour);
struct MergeResult {
    std::vector<Site> sites;
    size_t reference = 0;
    size_t shadow = 0;
    Mask shadowSites;
};
MergeResult mergePlain(const std::vector<RawFrame>&, const Options&, const Mask& selection = {},
                       bool trackShadow = false);
// How one site got its value, for --explain.
struct FrameTrace {
    size_t input = 0;  // One-based input index within the group
    SampleState state = SampleState::missing;
    bool interpolated = false;  // Read through a motion field, over several sites
    double raw = 0, black = 0, white = 0, exposure = 0;
    double response = 1;  // Reading / linear, divided out of the fraction
    double fraction = 0, rate = 0, sigma = 0, weight = 0;
};
struct GroupTrace {
    std::vector<FrameTrace> frames;
    Site merged;
    double gain = 1, offset = 0;
    double share = 0;  // Of the composite; between 0 and 1 where groups blend
};
struct PixelTrace {
    Point at{};
    std::vector<GroupTrace> groups;
    Site composite, repaired;
    Site aligned;                     // After the correction of chromatic aberration
    std::array<double, 2> fringe{};   // Where this site's colour sees the point green sees here
    double flatGain = 1;
    std::array<double, 9> neighbours{};  // Repaired mosaic around the pixel; NaN outside
    bool planes = false, edge = false;
    RGB camera{}, output{};
    uint32_t flags = 0;
};
struct SiteMerge {
    Site site;
    bool shadow = false;
};
// Whether --consistency applies: `on`, or `auto` with --align apply.
bool checksConsistency(const Options&);
// `reference`: the bracket's reference frame, whose clipping enables the consistency
// rules (merge.cpp); null merges without them. With `weights`, also gives each
// frame's share of the merge.
SiteMerge mergeSite(const std::vector<RawFrame>&, int row, int col, const Options&,
                    const RawFrame* reference = nullptr, std::vector<double>* weights = nullptr);
// The readings behind `merged`, the group's merged site.
std::vector<FrameTrace> traceSite(const std::vector<RawFrame>&, size_t reference, int row, int col,
                                  const Site& merged, const Options&);
// Frame of a bracket the merge uses as its motion and deghosting reference.
size_t findReference(const std::vector<RawFrame>&, const Options&);
// Quads where a frame departs from the reference by more than --deghost-ev
// (empty when deghosting is off), and whether a site is within a quad of one.
Mask motionQuads(const std::vector<RawFrame>&, size_t reference, const Options&);
bool nearMotion(const Mask& motion, const Layout&, int row, int col);
// With --demosaic splat: every frame's samples of each colour interpolated at
// each pixel through its motion and merged there (docs/ALIGNMENT.md, stage 3).
// Sites are full-colour, three per pixel (pixel-major).
MergeResult mergeSplat(const std::vector<RawFrame>&, const Options&, const Mask& selection = {},
                       bool trackShadow = false);

// Motion of a frame against the global reference (docs/ALIGNMENT.md): the
// reference site (row, col) is seen at (row, col) + at(row, col) in the frame.
// Displacements are per tile, in sites, bilinear between tile centres. The
// field is camera motion: tiles whose estimate agrees with the frame's rigid
// camera model keep it, the others take the model.
struct MotionField {
    int tileRows = 0, tileCols = 0, tileSites = 128;
    std::vector<float> dy, dx, std;  // std: translation uncertainty of measured tiles
    std::vector<uint8_t> measured;   // The tile's own estimate is used
    std::vector<uint8_t> scene;      // Departs from the model coherently with its neighbours
    std::array<double, 2> at(double row, double col) const;
};
struct FrameAlignment {
    size_t group = 0, frame = 0;      // Position in the exposure-sorted groups at estimation
    size_t input = 0;                 // Zero-based input index within the group
    size_t alignedTo = 0;             // Index into Alignment::frames
    bool reference = false, aligned = false;
    bool inherited = false;           // Too little overlap: motion of alignedTo, same bracket
    bool unconstrained = false;       // Estimated, but too few consistent tiles to trust
    size_t coverage = 0, overlap = 0, measuredTiles = 0, inlierTiles = 0;
    size_t ownTiles = 0;              // Inherited frames: tiles that keep their own estimate
    std::array<double, 2> shift{};    // Global translation, sites (rows, columns)
    double gainEv = 0;                // Log2 rate ratio against the reference
    double residualScale = 0, uncertainty = 0, medianShift = 0, maxShift = 0;
    double modelRms = 0;             // Inlier tiles' departure from the rigid camera model
    double roll = 0;                  // Rotation about the frame centre, milliradians
    MotionField field;
};
struct Alignment { std::vector<FrameAlignment> frames; };
// `reference` indexes the first group's exposure-sorted frames.
Alignment estimateAlignment(const FrameGroups&, size_t reference, const Options&, Warnings&);

struct BlockCheck { int row, col; RGB ev; std::array<size_t, 3> samples; bool flagged; };
struct NDResult {
    RGB ev{}, measured{}, mad{};
    std::array<size_t, 3> samples{}, sites{};  // Frame observations and distinct sites per colour
    std::optional<double> sceneDrift;
    size_t sceneDriftSamples = 0;
    std::vector<BlockCheck> blocks;
};
// Measures the attenuation of `filtered` against the merged `reference` group on
// `calibration` sites (empty: all), and scene drift on `drift` sites, which the
// filtered frames record without attenuation.
NDResult calibrateND(const MergeResult& merged, const std::vector<RawFrame>& reference,
                     const std::vector<RawFrame>& filtered, const Mask& calibration, const Mask& drift,
                     const std::optional<RGB>& manualEV, const std::string& group,
                     const Options&, Warnings&);

// Additive offset between a group and the composite of earlier groups (glare
// veil, flare or a small level mismatch), measured where both are precise and
// interpolated into the sites the group supplies.
struct OffsetMatch {
    size_t samples = 0, knownCells = 0, corrected = 0, unresolved = 0, uncertain = 0;
    RGB median{}, share{};  // Applied offset and its share of the uncorrected signal (medians)
    // A field needs an anchor cell in every colour; without one nothing is corrected.
    std::array<bool, 3> anchored{};
    // "no_sites" (the group inserted nothing), "no_overlap" (a colour has no
    // anchor) or "corrected".
    std::string status;
};

struct GroupResult {
    RGB ev{};
    std::optional<NDResult> calibration;
    std::optional<OffsetMatch> match;
    size_t measuredSites = 0, boundSites = 0;
};

struct GroupMerge {
    MergeResult mosaic;
    std::vector<uint32_t> sources;
    std::vector<GroupResult> groups;
    size_t blendedSites = 0;  // Shared by several groups through grey masks
};
std::vector<InputGroup> readGroups(const fs::path&);
GroupMerge mergeGroups(const FrameGroups&, const Sidecars&, const Options&, Warnings&,
                       std::vector<PixelTrace>& traces);
// Every value but 0 selects. `strength` receives how much, 0 to 1, if the mask has more than
// one such value; with a single one it is a plain selection, whatever the value.
Mask readMask(const fs::path&, const RawFrame&, std::vector<float>* strength = nullptr);
void releaseMosaics(std::vector<RawFrame>&);

struct FlatField {
    std::string source;
    size_t maps = 0;
    RGB maxGain = unitWB;
};
// Per-site gains from the reference frame's GainMaps or a flat-field EXR (empty
// when there are none), and their application to merged sites.
std::vector<float> siteGains(const RawFrame& ref, const Options&, FlatField&);
void applyFlatField(std::vector<Site>&, const Layout&, const std::vector<float>& gains, FlatField&,
                    const Options&);
void repairSites(std::vector<Site>&, const Layout&, const RGB&, const Options&,
                 std::vector<uint32_t>& sources);

// Lateral chromatic aberration (chromatic.cpp): how far from green's image the lens
// puts red's and blue's, and how it smears them. Positions are from the centre of
// the lens's image, in half diagonals of its area.
struct LateralCurve {
    std::array<double, 3> radial{};  // Sites: (radial[0] + radial[1] r² + radial[2] r⁴) times the position
    std::array<double, 2> offset{};  // Sites (rows, columns), the same everywhere
    double reach = 1;                // Farthest radius measured; the radial part is constant beyond it
    size_t tiles = 0;                // Image tiles behind it
    double before = 0, after = 0;    // Median displacement of the tiles, and what the curve leaves of it
    double uncertainty = 0;          // From two halves of the tiles, in sites
    bool applied = false;
    std::array<double, 2> at(std::array<double, 2> position) const;

    // The colour's light at a point as a weighted mean of sharp light around it: on
    // the line through the centre, `along` sites outward, and on two rings.
    static constexpr std::array<double, 11> along{-4.5, -3, -2, -1, 0, 1, 2, 3, 4.5, 6.5, 9};
    static constexpr std::array<double, 2> rings{1, 2.5};
    static constexpr size_t shares = along.size() + rings.size(), knots = 4;
    using Shares = std::array<double, shares>;
    std::array<Shares, knots> smear{};  // At even steps of the radius from 0 to `reach`; each sums to 1
    size_t smearSites = 0;              // Sites behind it
    double smearBefore = 0, smearAfter = 0;  // Median relative misfit of sites it was not fitted to, without and with it
    bool smeared = false;               // Whether it is used
    Shares smearAt(double radius) const;
};
struct Lens {
    int top = 0, left = 0, height = 0, width = 0;  // Its part of the image
    std::array<LateralCurve, 3> curves;            // Green's stays empty
    std::array<double, 2> position(double row, double col) const;
    bool applied() const { return curves[0].applied || curves[2].applied; }
};
struct LateralFit {
    std::vector<Lens> lenses;  // One, or two side by side; none when not looked for
    bool applied() const { return std::any_of(lenses.begin(), lenses.end(), [](const Lens& l) { return l.applied(); }); }
    const Lens& lensAt(int row, int col) const;
    std::array<double, 2> at(int colour, int row, int col) const;
};
// From the merged sites, or from the report at --ca.
LateralFit measureLateral(const std::vector<Site>&, const Layout&, const Options&);
LateralFit readLateral(const RawFrame&, const Options&);
void correctLateral(std::vector<Site>&, const Layout&, const LateralFit&, const Options&,
                    std::vector<uint32_t>& sources);

struct Colour {
    RGB wb = unitWB;
    std::optional<Matrix> matrix;
    // The solver rawtoaces used ("spectral", "metadata", ...): --matrix auto
    // resolves to one of the first two. fallback says why auto chose metadata.
    std::string method, fallback;
    std::string illuminant;  // The spectral solver's illuminant, e.g. "d55"
    std::string wbSource;    // With --wb illuminant: "spectral" or "color_matrix"
    std::vector<std::string> databases;  // Spectral database search path
};
Colour configureColour(const std::vector<RawFrame>&, size_t, const Options&, Warnings&);
// Values of a whole image that are not set to 0 first: one thread would do that, and for
// images of this size it takes longer than computing them. Whoever makes one writes every value.
template<class T>
struct Unset : std::allocator<T> {
    template<class U> struct rebind { using other = Unset<U>; };
    template<class U> void construct(U* p) noexcept { ::new (static_cast<void*>(p)) U; }
    template<class U, class... Args> void construct(U* p, Args&&... args) { ::new (static_cast<void*>(p)) U(std::forward<Args>(args)...); }
};
template<class T> using Plane = std::vector<T, Unset<T>>;

struct Output {
    Plane<float> rgb, variance;
    Plane<uint16_t> frames;
    Plane<uint32_t> flags, sources;
    size_t flooredPixels = 0, edgePixels = 0;
    // What a pixel without a value has besides its colour.
    void leaveEmpty(size_t i, uint32_t itsFlags) {
        if (!variance.empty()) std::fill_n(variance.data() + i * 3, 3, 0.0f);
        if (!flags.empty()) flags[i] = itsFlags, frames[i] = 0;
        if (!sources.empty()) sources[i] = 0;
    }
    // Each worker writes only its own pixels' existing entries, even without --flags.
    struct Probe { RGB camera{}; bool edge = false; uint32_t flags = 0; };
    std::map<size_t, Probe> probes;
    Probe* probeAt(size_t i) {
        if (probes.empty()) return nullptr;
        auto it = probes.find(i);
        return it == probes.end() ? nullptr : &it->second;
    }
};
Output render(const std::vector<Site>&, const Layout&, const Colour&, double scale,
              const Options&, const std::vector<uint32_t>& sources);
// A caller's image in sensor order. The file may be in sensor order or upright: its
// rawfuse:orientation or its size tells which, and `scene` decides when both fit.
std::vector<float> readImage(const fs::path&, const RawFrame&, int& channels, bool scene);
int imageChannels(const fs::path&, const RawFrame&);
// Turns the output from sensor order to upright.
void turnUpright(Output&, const Layout& sensor, const Orientation&, unsigned threads);
// Colour is written as half floats when they hold every value, else as 32-bit; returns whether they do.
bool writeImage(const fs::path&, const Layout&, const Output&, const RawFrame&, const Colour&,
                double scale, double referenceAperture, std::optional<double> whiteLuminance, const Options&);
void writeCfa(const fs::path&, const Layout&, const std::vector<Site>&, const Options&,
              const std::vector<uint32_t>& sources);

void printHelp();
Options parseOptions(int, char**);
void run(const Options&);
extern std::atomic<bool> cancelled;  // Makes run() throw at its next step or rows

double number(const std::string&);
std::vector<double> numberList(const std::string&, size_t expected);
double median(std::vector<double>&);  // Requires a nonempty input
// Variance of the central distribution: a MAD start, then a 4σ-clipped second
// moment, which stays accurate for integer-quantized data where the MAD does not.
double robustVariance(std::vector<double>);  // Requires a nonempty input

// `step` rows at a time go to a worker: 1 for few and long ones.
template<class Function>
void parallelRows(int rows, unsigned threads, Function function, int step = 8) {
    const unsigned workers = std::min(threads, unsigned((rows + step - 1) / step));
    if (workers < 2) {
        for (int row = 0; row < rows; ++row) function(row);
        return;
    }
    std::atomic<int> next{0};
    std::mutex errorMutex;
    std::exception_ptr failure;
    auto work = [&] {
        try {
            for (int start = next.fetch_add(step); start < rows; start = next.fetch_add(step)) {
                if (cancelled) throw std::runtime_error("cancelled");
                for (int row = start; row < std::min(start + step, rows); ++row) function(row);
            }
        } catch (...) {
            std::lock_guard<std::mutex> lock(errorMutex);
            if (!failure) failure = std::current_exception();
            next.store(rows);
        }
    };
    std::vector<std::thread> pool;
    pool.reserve(workers - 1);
    try {
        for (unsigned i = 1; i < workers; ++i) pool.emplace_back(work);
    } catch (...) {
        next.store(rows);
        for (auto& thread : pool) thread.join();
        throw;
    }
    work();
    for (auto& thread : pool) thread.join();
    if (failure) std::rethrow_exception(failure);
}
}
