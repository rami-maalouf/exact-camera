#include <CameraWebController.h>
#include <cstdint>
#include <iostream>
#include <vector>

// exercise the compiled dependency with synthetic sony property bytes. no discovery or session.
template<typename T>
bool check(cli::CameraWebController& controller, const std::string& name,
           std::uint64_t current, const std::vector<T>& values) {
    cli::PropertyData data;
    data.currentValue = current;
    controller.formatPropertyData(data, nullptr, name,
        reinterpret_cast<const unsigned char*>(values.data()), values.size() * sizeof(T));
    bool ok = data.availableValues.size() == values.size() && !data.currentFormatted.empty();
    for (size_t i = 0; ok && i < values.size(); i++) {
        const auto& option = data.availableValues[i];
        ok = option.value == values[i] && !option.formatted.empty() &&
            (option.value != current || option.formatted == data.currentFormatted);
    }
    if (!ok) {
        std::cerr << name << " (" << data.currentFormatted << ") options:";
        for (const auto& option : data.availableValues)
            std::cerr << " " << option.hexValue << "=" << option.formatted;
        std::cerr << std::endl;
    }
    return ok;
}

int main() {
    cli::CameraWebController controller;
    bool ok = check<std::uint8_t>(controller, "movie-recording-frame-rate", 5, {3, 5, 7, 1});
    ok &= check<std::uint8_t>(controller, "movie-stabilization", 2, {1, 2, 3});
    ok &= check<std::uint16_t>(controller, "aperture", 560, {400, 560, 630});
    ok &= check<std::uint16_t>(controller, "exposure-compensation", 0xfed4, {300, 0, 0xfed4});
    ok &= check<std::uint16_t>(controller, "white-balance", 0, {0, 0x11, 0x14});
    ok &= check<std::uint16_t>(controller, "focus-mode", 3, {1, 3});
    ok &= check<std::uint32_t>(controller, "iso", 0xffffff, {0xffffff, 100, 125});
    ok &= check<std::uint32_t>(controller, "shutter-speed", 0x1003c, {0x10032, 0x1003c, 0x10050});
    ok &= check<std::uint32_t>(controller, "exposure-program-mode", 0x8051, {0x8051, 0x8053});
    return ok ? 0 : 1;
}
