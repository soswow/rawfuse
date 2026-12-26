// What the Swift code needs from OpenImageIO, as plain C.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RFImage RFImage;

// Reads an image as linear RGBA floats (alpha is 1) and, when present, rawfuse's flags.
// Returns NULL and writes a message on failure.
RFImage* rf_image_open(const char* path, char* error, int errorSize);
void rf_image_free(RFImage*);
int rf_image_width(const RFImage*);
int rf_image_height(const RFImage*);
const float* rf_image_pixels(const RFImage*);
const uint32_t* rf_image_flags(const RFImage*);  // NULL without a flags channel
int rf_image_channels(const RFImage*);
const char* rf_image_channel(const RFImage*, int index);
// A string attribute of the file, or NULL.
const char* rf_image_attribute(const RFImage*, const char* name);
// Reads every channel of one pixel from the file into `values`.
bool rf_image_read_pixel(const RFImage*, int row, int col, double* values, char* error, int errorSize);

// Masks have one byte per pixel, 0 or 255. A mask file selects where any channel is not zero.
uint8_t* rf_mask_read(const char* path, int* width, int* height, char* error, int errorSize);
void rf_mask_free(uint8_t*);
bool rf_mask_write(const char* path, int width, int height, const uint8_t* data, char* error, int errorSize);

#ifdef __cplusplus
}
#endif
