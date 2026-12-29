#include "Bridge.h"

#include <OpenEXR/ImfChannelList.h>
#include <OpenEXR/ImfFrameBuffer.h>
#include <OpenEXR/ImfHeader.h>
#include <OpenEXR/ImfInputFile.h>
#include <OpenEXR/ImfThreading.h>
#include <OpenImageIO/imageio.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <memory>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

namespace fs = std::filesystem;
namespace oiio = OIIO;
namespace exr = OPENEXR_IMF_NAMESPACE;

struct RFImage {
    std::string path, attribute;
    oiio::ImageSpec spec;
    std::unique_ptr<float[]> pixels;
    std::unique_ptr<uint32_t[]> flags;
};

namespace {
template<class T, class Function>
T guarded(char* error, int size, T failure, Function function) {
    try {
        return function();
    } catch (const std::exception& e) {
        if (error && size > 0) std::snprintf(error, size_t(size), "%s", e.what());
        return failure;
    }
}

std::unique_ptr<oiio::ImageInput> openInput(const std::string& path) {
    // Without this, OpenImageIO multiplies colours by an alpha channel.
    oiio::ImageSpec config;
    config.attribute("oiio:UnassociatedAlpha", 1);
    auto input = oiio::ImageInput::open(path, &config);
    if (!input) throw std::runtime_error("cannot open " + path + ": " + oiio::geterror());
    if (input->spec().deep || input->spec().depth != 1 || input->spec().width < 1 || input->spec().height < 1)
        throw std::runtime_error(path + " is not a flat image");
    return input;
}

// Reads colours and flags in one pass, on all processor cores. OpenImageIO would unpack the
// file once for the colours and again for the flags. Returns false for what it does not
// cover: other formats, several parts, and images without these three colours.
bool readEXR(const std::string& path, RFImage& image) {
    const auto& spec = image.spec;
    if (std::min({spec.channelindex("R"), spec.channelindex("G"), spec.channelindex("B")}) < 0) return false;
    try {
        const int threads = std::max(1, int(std::thread::hardware_concurrency()));
        if (exr::globalThreadCount() < threads) exr::setGlobalThreadCount(threads);
        exr::InputFile file(path.c_str(), threads);
        const auto& window = file.header().dataWindow();
        const auto& channels = file.header().channels();
        const int width = window.max.x - window.min.x + 1, height = window.max.y - window.min.y + 1;
        if (width != spec.width || height != spec.height || !channels.findChannel("R") || !channels.findChannel("G") || !channels.findChannel("B")) return false;
        exr::FrameBuffer buffer;
        const auto add = [&](const char* name, exr::PixelType type, void* data, size_t stride, double fill = 0) {
            // The file's first pixel may not be at 0, 0.
            buffer.insert(name, exr::Slice::Make(type, data, window, stride, stride * size_t(width), 1, 1, fill));
        };
        constexpr const char* names[] = {"R", "G", "B", "rawfuse: no such channel"};  // Alpha is 1, whatever the file has
        for (int c = 0; c < 4; ++c) add(names[c], exr::FLOAT, image.pixels.get() + c, 4 * sizeof(float), c == 3);
        if (image.flags) add("flags", exr::UINT, image.flags.get(), sizeof(uint32_t));
        file.setFrameBuffer(buffer);
        file.readPixels(window.min.y, window.max.y);
        return true;
    } catch (const std::exception&) {
        return false;  // OpenImageIO reads it, or says what is wrong
    }
}
}

RFImage* rf_image_open(const char* path, char* error, int errorSize) {
    return guarded<RFImage*>(error, errorSize, nullptr, [&] {
        auto image = std::make_unique<RFImage>();
        image->path = path;
        const auto input = openInput(path);
        image->spec = input->spec();
        const auto& spec = image->spec;
        const size_t size = size_t(spec.width) * size_t(spec.height);
        // Not set to 0 first, as every value is read.
        image->pixels.reset(new float[size * 4]);
        const int flags = spec.channelindex("flags");
        if (flags >= 0) image->flags.reset(new uint32_t[size]);
        if (readEXR(image->path, *image)) return image.release();
        int colours[3] = {spec.channelindex("R"), spec.channelindex("G"), spec.channelindex("B")};
        const bool rgb = *std::min_element(colours, colours + 3) >= 0;
        std::fill_n(image->pixels.get(), size * 4, 1.0f);
        const auto read = [&](int first, int last, oiio::TypeDesc type, void* data, oiio::stride_t stride) {
            if (!input->read_image(0, 0, first, last, type, data, stride))
                throw std::runtime_error("cannot read " + image->path + ": " + input->geterror());
        };
        constexpr oiio::stride_t pixel = 4 * sizeof(float);
        if (rgb && colours[1] == colours[0] + 1 && colours[2] == colours[1] + 1)
            read(colours[0], colours[2] + 1, oiio::TypeFloat, image->pixels.get(), pixel);
        else if (rgb)
            for (int c = 0; c < 3; ++c) read(colours[c], colours[c] + 1, oiio::TypeFloat, image->pixels.get() + c, pixel);
        else {  // One channel, such as a mosaic, is shown as grey
            const int grey = std::max(0, spec.channelindex("Y"));
            read(grey, grey + 1, oiio::TypeFloat, image->pixels.get(), pixel);
            for (size_t i = 0; i < size; ++i) image->pixels[4 * i + 1] = image->pixels[4 * i + 2] = image->pixels[4 * i];
        }
        if (flags >= 0) read(flags, flags + 1, oiio::TypeUInt32, image->flags.get(), oiio::AutoStride);
        return image.release();
    });
}

void rf_image_free(RFImage* image) { delete image; }
int rf_image_width(const RFImage* image) { return image->spec.width; }
int rf_image_height(const RFImage* image) { return image->spec.height; }
const float* rf_image_pixels(const RFImage* image) { return image->pixels.get(); }
const uint32_t* rf_image_flags(const RFImage* image) { return image->flags.get(); }
int rf_image_channels(const RFImage* image) { return image->spec.nchannels; }
const char* rf_image_channel(const RFImage* image, int index) { return image->spec.channelnames[size_t(index)].c_str(); }

const char* rf_image_attribute(const RFImage* image, const char* name) {
    const auto* found = image->spec.find_attribute(name, oiio::TypeString);
    return found ? found->get_ustring().c_str() : nullptr;  // Interned, so it stays valid
}

bool rf_image_read_pixel(const RFImage* image, int row, int col, double* values, char* error, int errorSize) {
    return guarded(error, errorSize, false, [&] {
        const auto input = openInput(image->path);
        const auto& spec = input->spec();
        if (spec.width != image->spec.width || spec.height != image->spec.height || spec.channelnames != image->spec.channelnames)
            throw std::runtime_error(image->path + " changed since it was opened; open it again");
        if (row < 0 || col < 0 || row >= spec.height || col >= spec.width) throw std::runtime_error("outside the image");
        // Doubles hold both floats and 32-bit integers exactly.
        const auto read = [&](int c, auto example, oiio::TypeDesc type) {
            std::vector<decltype(example)> plane(size_t(spec.width));
            if (!input->read_scanlines(0, 0, spec.y + row, spec.y + row + 1, 0, c, c + 1, type, plane.data()))
                throw std::runtime_error("cannot read the pixel: " + input->geterror());
            values[c] = double(plane[size_t(col)]);
        };
        for (int c = 0; c < spec.nchannels; ++c) {
            if (spec.channelformat(c).is_floating_point()) read(c, 0.0f, oiio::TypeFloat);
            else read(c, uint32_t(0), oiio::TypeUInt32);
        }
        return true;
    });
}

uint8_t* rf_mask_read(const char* path, int* width, int* height, char* error, int errorSize) {
    return guarded<uint8_t*>(error, errorSize, nullptr, [&] {
        const auto input = openInput(path);
        const auto& spec = input->spec();
        const size_t size = size_t(spec.width) * size_t(spec.height), n = spec.nchannels >= 3 ? 3 : 1;  // As rawfuse reads it
        std::vector<float> values(size * n);
        if (!input->read_image(0, 0, 0, int(n), oiio::TypeFloat, values.data()))
            throw std::runtime_error("cannot read " + std::string(path) + ": " + input->geterror());
        auto mask = std::make_unique<uint8_t[]>(size);
        for (size_t i = 0; i < size; ++i)
            for (size_t c = 0; c < n; ++c) {
                const float v = std::abs(values[i * n + c]);
                if (!std::isfinite(v)) throw std::runtime_error(std::string(path) + ": non-finite mask value");
                if (v == 0) continue;
                const auto level = std::lround(std::min(v, 1.0f) * 255);
                mask[i] = std::max(mask[i], uint8_t(std::max(level, 1L)));
            }
        // One value besides 0 is a plain selection.
        const auto first = std::find_if(mask.get(), mask.get() + size, [](uint8_t v) { return v != 0; });
        if (std::all_of(first, mask.get() + size, [&](uint8_t v) { return v == 0 || v == *first; }))
            std::replace_if(first, mask.get() + size, [](uint8_t v) { return v != 0; }, uint8_t(255));
        *width = spec.width;
        *height = spec.height;
        return mask.release();
    });
}

void rf_mask_free(uint8_t* mask) { delete[] mask; }

bool rf_mask_write(const char* path, int width, int height, const uint8_t* data, char* error, int errorSize) {
    return guarded(error, errorSize, false, [&] {
        // A private directory beside the target keeps simultaneous saves separate.
        const fs::path target(path);
        auto folder = (target.parent_path() / ".rawfuse-mask-XXXXXX").string();
        if (!mkdtemp(folder.data())) throw std::runtime_error("cannot stage mask beside " + target.string());
        struct Cleanup {
            fs::path directory;
            ~Cleanup() { std::error_code ignored; fs::remove_all(directory, ignored); }
        } cleanup{folder};
        const auto partial = cleanup.directory / "mask.png";
        const auto output = oiio::ImageOutput::create(partial.string());
        const bool written = output && output->open(partial.string(), oiio::ImageSpec(width, height, 1, oiio::TypeUInt8)) &&
            output->write_image(oiio::TypeUInt8, data) && output->close();
        if (!written) throw std::runtime_error("cannot write " + target.string() + ": " +
                                               (output ? output->geterror() : oiio::geterror()));
        fs::rename(partial, target);
        return true;
    });
}
