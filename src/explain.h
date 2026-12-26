#pragma once

#include "pipeline.h"

#include <iosfwd>
#include <nlohmann/json.hpp>

namespace rawfuse {
// What --explain prints and stores in the report. `scale` turns a rate into output units.
struct ExplainContext {
    const Options& options;
    const RawFrame& reference;
    const Colour& colour;
    double scale;
};
void printExplanation(std::ostream&, const PixelTrace&, const ExplainContext&);
nlohmann::ordered_json explanationReport(const PixelTrace&, const ExplainContext&);
}
