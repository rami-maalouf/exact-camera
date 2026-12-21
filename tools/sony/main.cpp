#include <algorithm>
#include <charconv>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <memory>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <unistd.h>

#include <json/json.h>
#include "CameraWebController.h"

namespace {
using namespace std::chrono_literals;

const std::set<std::string> settings{
    "exposure-program-mode", "aperture", "shutter-speed", "iso", "exposure-compensation",
    "white-balance", "focus-mode", "movie-recording-frame-rate", "movie-stabilization"
};

Json::Value failure(const std::string& message) {
    Json::Value reply;
    reply["success"] = false;
    reply["message"] = message;
    return reply;
}

Json::Value object(const std::string& input, const char* error) {
    Json::CharReaderBuilder builder;
    Json::CharReaderBuilder::strictMode(&builder.settings_);
    builder["stackLimit"] = 32;
    std::unique_ptr<Json::CharReader> reader(builder.newCharReader());
    Json::Value parsed;
    if (!reader->parse(input.data(), input.data() + input.size(), &parsed, nullptr) || !parsed.isObject()) {
        throw std::invalid_argument(error);
    }
    return parsed;
}

std::string field(const Json::Value& request, const char* key) {
    if (!request[key].isString() || request[key].asString().empty()) {
        throw std::invalid_argument(std::string("Missing or invalid field: ") + key);
    }
    return request[key].asString();
}

std::optional<std::uint64_t> hexValue(const std::string& value) {
    if (value.size() < 3 || value.size() > 18 || value[0] != '0' ||
        (value[1] != 'x' && value[1] != 'X')) return std::nullopt;
    std::uint64_t number;
    const auto end = value.data() + value.size();
    const auto parsed = std::from_chars(value.data() + 2, end, number, 16);
    if (parsed.ec != std::errc{} || parsed.ptr != end) return std::nullopt;
    return number;
}

class Session {
    cli::CameraWebController controller;
    std::set<std::string> usbIds;
    std::set<std::string> connected;
    std::set<std::string> claimed;

    Json::Value response(const cli::ApiResponse& result) {
        auto reply = object(controller.toJson(result), "Invalid camera response.");
        if (!reply["success"].isBool()) return failure("Missing camera result.");
        return reply;
    }

    Json::Value list() {
        usbIds.clear();
        auto cameras = controller.getAvailableCameras();
        cameras.erase(std::remove_if(cameras.begin(), cameras.end(), [](const auto& camera) {
            return camera.connectionType != "USB" || camera.id.empty();
        }), cameras.end());
        auto reply = object(controller.toJson(cameras), "Invalid camera list.");
        // the upstream vector serializer omits the transport field.
        for (auto& camera : reply["cameras"]) {
            camera["connectionType"] = "USB";
            usbIds.insert(field(camera, "id"));
        }
        return reply;
    }

    std::string priority(const std::string& id) {
        const auto read = controller.getPriorityKey(id);
        const auto key = read.data.find("setting");
        return read.success && key != read.data.end() ? key->second : "";
    }

    Json::Value selectPriority(const std::string& id, const std::string& target) {
        const auto result = controller.setPriorityKey(id, target);
        if (!result.success) return response(result);
        if (target == "pc-remote") claimed.insert(id);
        const auto until = std::chrono::steady_clock::now() + 1s;
        do {
            if (priority(id) == target) return response(result);
            std::this_thread::sleep_for(50ms);
        } while (std::chrono::steady_clock::now() < until);
        return failure("Camera control priority was not confirmed. Check the camera and reconnect.");
    }

    Json::Value disconnect(const std::string& id) {
        bool restored = true;
        if (claimed.erase(id)) {
            const auto current = priority(id);
            restored = current == "camera-position" ||
                (current == "pc-remote" && selectPriority(id, "camera-position")["success"].asBool());
        }
        const auto result = controller.disconnectCamera(id);
        if (result.success) connected.erase(id);
        if (!restored) return failure("Check the camera's control priority before continuing.");
        return response(result);
    }

    Json::Value set(const std::string& id, const Json::Value& request) {
        const auto name = field(request, "name");
        if (!settings.count(name)) return failure("This setting cannot be changed in Camera Deck.");
        const auto value = field(request, "value");
        const auto target = hexValue(value);
        if (!target) return failure("Use a hexadecimal value offered by the camera.");
        const auto result = controller.setPropertyGeneric(id, name, value);
        if (!result.success) return response(result);

        // the sdk acknowledges a queued write before the camera applies it.
        // only repeat reads, leaving a short settling period for mode changes.
        using Clock = std::chrono::steady_clock;
        const auto start = Clock::now();
        const auto deadline = start + 1s;
        auto delay = 20ms;
        while (Clock::now() < deadline) {
            const auto read = controller.getPropertyGeneric(id, name);
            const auto current = read.data.find("value");
            if (read.success && current != read.data.end()) {
                const auto actual = hexValue(current->second);
                // the sdk can sign-extend a negative 16-bit exposure adjustment.
                if (actual && (*actual == *target || (name == "exposure-compensation" &&
                    static_cast<std::uint16_t>(*actual) == static_cast<std::uint16_t>(*target)))) {
                    if (name == "exposure-program-mode") std::this_thread::sleep_until(start + 500ms);
                    return response(result);
                }
            }
            std::this_thread::sleep_until(std::min(deadline, Clock::now() + delay));
            delay = std::min(150ms, delay * 2);
        }
        return failure("The camera did not confirm the change. Refresh to check the current value.");
    }

public:
    Json::Value run(const Json::Value& request) {
        if (!controller.isSDKInitialized()) return failure("Sony Camera Remote SDK failed to initialize.");
        const auto op = field(request, "op");
        if (op == "list") return list();

        const auto id = field(request, "id");
        if (op == "connect") {
            if (!usbIds.count(id)) return failure("Select a discovered USB camera.");
            const auto result = controller.connectCamera("remote", id);
            if (result.success) connected.insert(id);
            return response(result);
        }
        if (!connected.count(id)) return failure("Camera not connected.");
        if (op == "disconnect") return disconnect(id);
        if (op == "priority") return response(controller.getPriorityKey(id));
        if (op == "claim") {
            const auto current = priority(id);
            if (current == "pc-remote") return response(controller.getPriorityKey(id));
            if (current != "camera-position") return failure("Unknown camera control priority.");
            return selectPriority(id, "pc-remote");
        }
        if (op == "snapshot") return response(controller.getAllProperties(id));
        if (op == "get") return response(controller.getPropertyGeneric(id, field(request, "name")));
        if (op == "set") return set(id, request);
        return failure("Unknown camera operation.");
    }

    void close() {
        const auto remaining = connected;
        for (const auto& id : remaining) disconnect(id);
    }
};
}  // namespace

int main() {
    // reserve the original pipe before the controller initializes the sdk.
    // redirect the fd itself so printf and background worker logs also go to stderr.
    const int replies = dup(STDOUT_FILENO);
    if (replies < 0 || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) return 1;
    std::signal(SIGPIPE, SIG_IGN);
    Json::StreamWriterBuilder writer;
    writer["indentation"] = "";
    writer["commentStyle"] = "None";
    Session session;
    std::string line;
    while (std::getline(std::cin, line)) {
        Json::Value reply;
        try {
            reply = session.run(object(line, "Invalid camera request."));
        } catch (const std::exception& e) {
            reply = failure(e.what());
        }
        const auto message = Json::writeString(writer, reply);
        if (dprintf(replies, "%s\n", message.c_str()) < 0) break;
    }
    session.close();
    close(replies);
}
