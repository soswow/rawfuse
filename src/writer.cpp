#include "pipeline.h"

#include <Imath/half.h>
#include <OpenEXR/ImfChannelList.h>
#include <OpenEXR/ImfChromaticitiesAttribute.h>
#include <OpenEXR/ImfFloatAttribute.h>
#include <OpenEXR/ImfFrameBuffer.h>
#include <OpenEXR/ImfHeader.h>
#include <OpenEXR/ImfIntAttribute.h>
#include <OpenEXR/ImfMatrixAttribute.h>
#include <OpenEXR/ImfOutputFile.h>
#include <OpenEXR/ImfStandardAttributes.h>
#include <OpenEXR/ImfStringAttribute.h>
#include <OpenEXR/ImfVecAttribute.h>
#include <OpenImageIO/imageio.h>

#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace rawfuse {
namespace exr = OPENEXR_IMF_NAMESPACE;
namespace imath = IMATH_NAMESPACE;
namespace {

void addChannel(exr::Header& header, exr::FrameBuffer& buffer, const char* name,
                exr::PixelType type, const void* data, size_t stride, int width) {
    header.channels().insert(name, exr::Channel(type));
    buffer.insert(name, exr::Slice(type, const_cast<char*>(static_cast<const char*>(data)),
                                  stride, stride * width));
}

void headerAttributes(exr::Header& header, const RawFrame& reference, const Colour& colour,
                      double scale, double referenceAperture, std::optional<double> whiteLuminance,
                      const Options& o) {
    header.insert("rawfuse:version", exr::StringAttribute(RAWFUSE_VERSION));
    header.insert("rawfuse:space", exr::StringAttribute(o.space == "aces" ? "aces-ap0" : "camera"));
    header.insert("rawfuse:orientation", exr::IntAttribute(reference.orientation.exif()));
    header.insert("rawfuse:exposureReference", exr::FloatAttribute(float(scale)));
    header.insert("rawfuse:referenceFNumber", exr::FloatAttribute(float(referenceAperture)));
    header.insert("rawfuse:whiteBalance", exr::V3fAttribute(
        imath::V3f(float(colour.wb[0]), float(colour.wb[1]), float(colour.wb[2]))));
    if (colour.matrix) {
        imath::M33f values;
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j) values[i][j] = float((*colour.matrix)[i][j]);
        header.insert("rawfuse:matrix", exr::M33fAttribute(values));
    }
    if (!colour.method.empty()) header.insert("rawfuse:matrixMethod", exr::StringAttribute(colour.method));
    if (!colour.illuminant.empty()) header.insert("rawfuse:illuminant", exr::StringAttribute(colour.illuminant));
    if (whiteLuminance) exr::addWhiteLuminance(header, float(*whiteLuminance));
    header.insert("rawfuse:report", exr::StringAttribute(o.report.filename().string()));
    if (o.space == "aces") {
        exr::addChromaticities(header, exr::Chromaticities(
            {0.7347f, 0.2653f}, {0, 1}, {0.0001f, -0.0770f}, {0.32168f, 0.33767f}));
    }
    const auto& meta = reference.metadata;
    if (!meta.captureDate.empty()) exr::addCapDate(header, meta.captureDate);
    if (o.normalize == "geomean") {
        exr::addExpTime(header, float(scale));
        exr::addIsoSpeed(header, 100);
        exr::addAperture(header, float(referenceAperture));
    }
}

} // namespace

namespace {

// Moves pixels between sensor order and upright.
template<class Values>
Values turned(const Values& in, size_t channels, const Layout& sensor, const Orientation& by,
              bool toSensor, unsigned threads) {
    Values out(in.size());
    const auto upright = by.upright(sensor);
    parallelRows(upright.height, threads, [&](int row) {
        for (int col = 0; col < upright.width; ++col) {
            const auto p = by.toSensor({row, col}, sensor);
            const size_t a = upright.index(row, col) * channels, b = sensor.index(p.row, p.col) * channels;
            for (size_t c = 0; c < channels; ++c) out[(toSensor ? b : a) + c] = in[(toSensor ? a : b) + c];
        }
    });
    return out;
}

// How the image in a caller's file is turned from sensor order; nothing when no way fits its size.
std::optional<Orientation> storedAs(const OIIO::ImageSpec& spec, const RawFrame& frame, bool scene) {
    const auto fits = [&](const Orientation& o) {
        const auto size = o.upright(frame.layout);
        return spec.width == size.width && spec.height == size.height;
    };
    if (const auto stated = Orientation::fromExif(spec.get_int_attribute("rawfuse:orientation")); stated && fits(*stated))
        return stated;
    // People paint a mask on the picture they see. A flat field belongs to the sensor.
    if (scene && fits(frame.orientation)) return frame.orientation;
    for (const auto& o : {Orientation{}, frame.recorded}) if (fits(o)) return o;
    return std::nullopt;
}

std::unique_ptr<OIIO::ImageInput> openImage(const fs::path& path, const RawFrame& frame) {
    OIIO::ImageSpec config;
    config.attribute("oiio:UnassociatedAlpha", 1);
    auto in = OIIO::ImageInput::open(path.string(), &config);
    if (!in) throw std::runtime_error("could not open " + path.string() + ": " + OIIO::geterror());
    const auto& spec = in->spec();
    if (!storedAs(spec, frame, false) || spec.depth != 1 ||
        spec.deep || spec.nchannels < 1 || spec.nchannels > 4)
        throw std::runtime_error(path.string() + ": expected a full active-area image with 1 to 4 channels");
    return in;
}

} // namespace

std::optional<Orientation> Orientation::fromExif(int value) {
    for (int flip = 0; flip < 8; ++flip) if (Orientation{flip}.exif() == value) return Orientation{flip};
    return std::nullopt;
}

int imageChannels(const fs::path& path, const RawFrame& frame) {
    return openImage(path, frame)->spec().nchannels;
}

std::vector<float> readImage(const fs::path& path, const RawFrame& frame, int& channels, bool scene) {
    const auto& layout = frame.layout;
    auto in = openImage(path, frame);
    channels = in->spec().nchannels;
    std::vector<float> result(layout.size() * channels);
    if (!in->read_image(0, 0, 0, channels, OIIO::TypeFloat, result.data()))
        throw std::runtime_error(path.string() + ": " + in->geterror());
    const auto stored = storedAs(in->spec(), frame, scene).value();
    return stored.any() ? turned(result, size_t(channels), layout, stored, true, 1) : result;
}

void turnUpright(Output& output, const Layout& sensor, const Orientation& by, unsigned threads) {
    if (!by.any()) return;
    const auto turn = [&](auto& plane, size_t channels) {
        if (!plane.empty()) plane = turned(plane, channels, sensor, by, false, threads);
    };
    turn(output.rgb, 3);
    turn(output.variance, 3);
    turn(output.frames, 1);
    turn(output.flags, 1);
    turn(output.sources, 1);
}

Mask readMask(const fs::path& path, const RawFrame& frame, std::vector<float>* strength) {
    if (path.empty()) return {};
    const auto& layout = frame.layout;
    int channels;
    const auto image = readImage(path, frame, channels, true);
    Mask mask(layout.size());
    std::vector<float> values(strength ? layout.size() : 0);
    float only = 0;  // The first value that selects
    bool grey = false;
    for (size_t i = 0; i < layout.size(); ++i) {
        float brightest = 0;
        for (int c = 0; c < (channels >= 3 ? 3 : 1); ++c) {
            const float value = image[i * channels + c];
            if (!std::isfinite(value)) throw std::runtime_error(path.string() + ": non-finite mask value");
            mask[i] |= value != 0;
            brightest = std::max(brightest, std::abs(value));
        }
        if (!strength || !mask[i]) continue;
        values[i] = std::min(brightest, 1.0f);
        if (only == 0) only = values[i];
        grey |= values[i] != only;
    }
    if (grey) *strength = std::move(values);
    return mask;
}

bool writeImage(const fs::path& path, const Layout& layout, const Output& output,
                const RawFrame& ref, const Colour& colour,
                double scale, double referenceAperture, std::optional<double> whiteLuminance, const Options& o) {
    exr::Header header(layout.width, layout.height);
    header.compression() = o.compression == "none" ? exr::NO_COMPRESSION : exr::ZIP_COMPRESSION;
    headerAttributes(header, ref, colour, scale, referenceAperture, whiteLuminance, o);
    exr::FrameBuffer buffer;
    constexpr const char* rgbNames[] = {"R", "G", "B"};
    constexpr const char* varNames[] = {"var.R", "var.G", "var.B"};
    // Half rounds by at most 1 part in 2048, below the noise, and takes a third of the space.
    // Variances stay float: most are too small for half, as a tiny --floor is, which must not become 0.
    Plane<imath::half> frameCounts, rgb;
    std::atomic<bool> fits{o.outputFloor <= 0 || o.outputFloor >= HALF_NRM_MIN};
    if (fits) {
        rgb.resize(output.rgb.size());
        const size_t values = size_t(layout.width) * 3;
        parallelRows(layout.height, o.threads, [&](int row) {
            const float* from = output.rgb.data() + size_t(row) * values;
            if (!std::all_of(from, from + values, [](float value) { return std::abs(value) <= HALF_MAX; })) fits = false;
            if (fits) std::copy(from, from + values, rgb.data() + size_t(row) * values);
        });
    }
    for (int c = 0; c < 3; ++c) {
        if (fits) addChannel(header, buffer, rgbNames[c], exr::HALF, rgb.data() + c, 3 * sizeof(imath::half), layout.width);
        else addChannel(header, buffer, rgbNames[c], exr::FLOAT, output.rgb.data() + c, 3 * sizeof(float), layout.width);
        if (o.variance)
            addChannel(header, buffer, varNames[c], exr::FLOAT, output.variance.data() + c, 3 * sizeof(float), layout.width);
    }
    if (o.flags) {
        frameCounts.resize(output.frames.size());
        parallelRows(layout.height, o.threads, [&](int row) {
            for (size_t i = layout.index(row, 0); i < layout.index(row + 1, 0); ++i)
                frameCounts[i] = float(std::min(int(output.frames[i]), 65504));
        });
        addChannel(header, buffer, "frames", exr::HALF, frameCounts.data(), sizeof(imath::half), layout.width);
        addChannel(header, buffer, "flags", exr::UINT, output.flags.data(), sizeof(uint32_t), layout.width);
        if (!output.sources.empty())
            addChannel(header, buffer, "source", exr::UINT, output.sources.data(), sizeof(uint32_t), layout.width);
    }
    exr::OutputFile file(path.string().c_str(), header, int(o.threads));
    file.setFrameBuffer(buffer);
    file.writePixels(layout.height);
    return fits;
}

void writeCfa(const fs::path& path, const Layout& layout, const std::vector<Site>& sites,
              const Options& o, const std::vector<uint32_t>& sources) {
    exr::Header header(layout.width, layout.height);
    header.compression() = exr::ZIP_COMPRESSION;
    header.insert("rawfuse:version", exr::StringAttribute(RAWFUSE_VERSION));
    header.insert("rawfuse:orientation", exr::IntAttribute(Orientation{}.exif()));
    header.insert("rawfuse:cfa", exr::StringAttribute(layout.pattern()));
    header.insert("rawfuse:space", exr::StringAttribute("camera-cfa-per-second"));
    std::vector<uint32_t> flags;
    flags.reserve(sites.size());
    for (const auto& site : sites) flags.push_back(site.flags);
    exr::FrameBuffer buffer;
    addChannel(header, buffer, "Y", exr::FLOAT, &sites.front().signal, sizeof(Site), layout.width);
    addChannel(header, buffer, "var", exr::FLOAT, &sites.front().variance, sizeof(Site), layout.width);
    addChannel(header, buffer, "flags", exr::UINT, flags.data(), sizeof(uint32_t), layout.width);
    if (!sources.empty())
        addChannel(header, buffer, "source", exr::UINT, sources.data(), sizeof(uint32_t), layout.width);
    exr::OutputFile file(path.string().c_str(), header, int(o.threads));
    file.setFrameBuffer(buffer);
    file.writePixels(layout.height);
}
}
