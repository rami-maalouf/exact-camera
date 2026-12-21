#pragma once

#include <cstdlib>
#include <iostream>
#include <string>
#include <unordered_map>
#include <vector>
#include <json/json.h>

// only on the protocol test target's include path. model a delayed sdk write
// and log every side effect to catch retries, including writes during failures.
namespace cli {
struct CameraInfo {
    std::string id, connectionType;
};

struct ApiResponse {
    bool success;
    std::string message;
    std::unordered_map<std::string, std::string> data;
};

class CameraWebController {
    std::string pending;
    std::string priority = std::getenv("TEST_PRIORITY") ? std::getenv("TEST_PRIORITY") : "camera-position";
    std::string requested;
    int priorityReads = 0;
    int reads = 0;

public:
    CameraWebController() { std::printf("sdk initialized\n"); }
    ~CameraWebController() { std::cout << "sdk closed" << std::endl; }
    bool isSDKInitialized() const { return !std::getenv("TEST_SDK_FAILED"); }
    std::vector<CameraInfo> getAvailableCameras() {
        return {{"wireless", "Network"}, {"usb", "USB"}, {"", "USB"}};
    }
    ApiResponse connectCamera(const std::string& mode, const std::string& id) {
        std::cout << "connect " << mode << " " << id << std::endl;
        return {mode == "remote" && id == "usb", "connected", {}};
    }
    ApiResponse disconnectCamera(const std::string& id) {
        std::cout << "disconnect " << id << std::endl;
        return {true, "disconnected", {}};
    }
    ApiResponse getPriorityKey(const std::string&) {
        if (!requested.empty() && ++priorityReads >= 2 && !std::getenv("TEST_PRIORITY_STUCK")) {
            priority = requested;
            requested.clear();
        }
        return {true, "", {{"setting", priority}}};
    }
    ApiResponse setPriorityKey(const std::string&, const std::string& key) {
        std::cout << "priority " << key << std::endl;
        requested = key;
        priorityReads = 0;
        return {true, "", {{"setting", key}}};
    }
    ApiResponse getAllProperties(const std::string&) {
        return {true, "snapshot", {}};
    }
    ApiResponse getPropertyGeneric(const std::string&, const std::string& name) {
        if (name == "exception") throw std::runtime_error("camera\nerror");
        if (name == "bad-response") return {true, name, {}};
        std::string value = "0x230";
        if (!pending.empty() && ++reads >= 3 && pending != "0xdead") {
            value = pending == "0xfed4" ? "0xFFFFFFFFFFFFFED4" : pending;
        }
        return {true, "", {{"property", name}, {"value", value}, {"reads", std::to_string(reads)}}};
    }
    ApiResponse setPropertyGeneric(const std::string&, const std::string& name, const std::string& value) {
        std::cout << "set " << name << " " << value << std::endl;
        if (value == "0xf") return {false, "locked", {}};
        pending = value;
        reads = 0;
        return {true, "accepted", {{"value", value}}};
    }
    std::string toJson(const ApiResponse& response) {
        if (response.message == "bad-response") return "{";
        Json::Value reply;
        reply["success"] = response.success;
        reply["message"] = response.message;
        for (const auto& pair : response.data) reply["data"][pair.first] = pair.second;
        if (response.message == "snapshot") {
            reply["data"]["properties"]["aperture"]["current_formatted"] = "f/5.6";
            reply["data"]["properties"]["iso"]["formatted"] = std::string(70000, 'x');
        }
        return reply.toStyledString();
    }
    std::string toJson(const std::vector<CameraInfo>& cameras) {
        Json::Value reply;
        reply["success"] = true;
        reply["cameras"] = Json::arrayValue;
        for (const auto& camera : cameras) {
            Json::Value info;
            info["id"] = camera.id;
            info["model"] = "ZV-E10M2";
            info["connected"] = false;
            reply["cameras"].append(info);
        }
        return reply.toStyledString();
    }
};
}  // namespace cli
