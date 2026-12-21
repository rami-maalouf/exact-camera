cmake_minimum_required(VERSION 3.21)
project(CameraDeckSony LANGUAGES CXX)

option(PROTOCOL_TEST "Build only a stand-in controller for protocol testing" OFF)
set(ALPHA_SDK_API "" CACHE PATH "Prepared crsdk/alpha-sdk-api checkout")
set(revision "225ab52937caab0e5a881eb282d5311e6c2d4205")
find_package(Git REQUIRED)
execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${ALPHA_SDK_API}" rev-parse HEAD
    OUTPUT_VARIABLE head OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
if(NOT head STREQUAL revision)
    message(FATAL_ERROR "Use crsdk/alpha-sdk-api at ${revision}. Found ${head}.")
endif()
execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${ALPHA_SDK_API}"
    diff --quiet HEAD -- api/server shared/core LICENSE RESULT_VARIABLE dirty)
if(NOT dirty EQUAL 0)
    message(FATAL_ERROR "Use an unmodified alpha-sdk-api checkout with local SDK files.")
endif()

set(server "${ALPHA_SDK_API}/api/server")
set(shared "${ALPHA_SDK_API}/shared")
set(json "${server}/third_party/jsoncpp")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# filter at enumeration for both list and connect. upstream infers the
# transport from the id, which can be a mac address for wi-fi cameras.
file(READ "${server}/src/CameraWebController.cpp" source)
set(enumerate "auto camera_info = camera_list->GetCameraObjectInfo(i);")
string(REPLACE "${enumerate}" "${enumerate}
        if (!camera_info || cli::parse_connection_type(camera_info->GetConnectionTypeName()) != cli::ConnectionType::USB) continue;"
    usb_source "${source}")
if(usb_source STREQUAL source)
    message(FATAL_ERROR "Cannot enforce USB-only discovery in this controller.")
endif()

# the app asks for remote priority explicitly after checking its original value.
string(FIND "${usb_source}" "// Set priority key to PC Remote to enable remote control" claim_start)
string(FIND "${usb_source}" "// IMPORTANT: Clean up any existing worker threads for this camera first" claim_end)
if(claim_start LESS 0 OR claim_end LESS_EQUAL claim_start)
    message(FATAL_ERROR "Cannot isolate the controller's automatic priority change.")
endif()
string(SUBSTRING "${usb_source}" 0 ${claim_start} before_claim)
string(SUBSTRING "${usb_source}" ${claim_end} -1 after_claim)
set(usb_source "${before_claim}${after_claim}")

# the generic setter preserves the camera-reported aperture type. use configured
# iso, not the instantaneous sensitivity calculated by auto iso.
string(REPLACE "\"set_aperture\", true" "\"set_aperture\", false" usb_source "${usb_source}")
string(REPLACE "case SDK::CrDevicePropertyCode::CrDeviceProperty_IsoCurrentSensitivity:" ""
    usb_source "${usb_source}")
if(usb_source MATCHES "targetCamera->set_priority_key_to_pc_remote" OR
   NOT usb_source MATCHES "\"set_aperture\", false")
    message(FATAL_ERROR "Unexpected camera controller revision.")
endif()

# sdk 2.02 returns individual bytes for movie frame rates. the upstream
# controller groups adjacent options into pairs in both read and write paths.
string(FIND "${usb_source}" "else if (propertyName == \"movie-recording-frame-rate\")" fps_start)
string(FIND "${usb_source}" "else if (propertyName == \"dro\")" fps_end)
if(fps_start LESS 0 OR fps_end LESS_EQUAL fps_start)
    message(FATAL_ERROR "Cannot isolate the frame rate formatter.")
endif()
math(EXPR fps_length "${fps_end} - ${fps_start}")
string(SUBSTRING "${usb_source}" ${fps_start} ${fps_length} formatter)
string(REPLACE "std::uint16_t" "std::uint8_t" byte_formatter "${formatter}")
string(REPLACE "${formatter}" "${byte_formatter}" usb_source "${usb_source}")
string(REPLACE "propertyName == \"movie-file-format\" || propertyName == \"movie-recording-frame-rate\" ||"
    "propertyName == \"movie-file-format\" ||" usb_source "${usb_source}")
string(REPLACE "propertyName == \"timecode-make\" || propertyName == \"movie-stabilization\" ||"
    "propertyName == \"timecode-make\" || propertyName == \"movie-stabilization\" || propertyName == \"movie-recording-frame-rate\" ||"
    usb_source "${usb_source}")

# disabled values are invalid, including for write confirmation and control ownership.
string(REPLACE "if (propertyName == \"unknown\") continue;"
    "if (propertyName == \"unknown\" || !properties[i].IsGetEnableCurrentValue()) continue;"
    usb_source "${usb_source}")
string(REPLACE "data.currentValue = properties[0].GetCurrentValue();"
    "if (!properties[0].IsGetEnableCurrentValue()) {
                SDK::ReleaseDeviceProperties(camera->get_device_handle(), properties);
                return data;
            }
            data.currentValue = properties[0].GetCurrentValue();"
    usb_source "${usb_source}")
string(REPLACE "auto priorityValue = properties[0].GetCurrentValue();"
    "if (!properties[0].IsGetEnableCurrentValue()) {
                SDK::ReleaseDeviceProperties(camera->get_device_handle(), properties);
                response.success = false;
                response.message = \"Camera control priority is unavailable.\";
                return response;
            }
            auto priorityValue = properties[0].GetCurrentValue();"
    usb_source "${usb_source}")
file(CONFIGURE OUTPUT "UsbController.cpp" CONTENT "${usb_source}" @ONLY)

if(PROTOCOL_TEST)
    add_executable(CameraDeckSonyTest main.cpp "${json}/jsoncpp.cpp")
    target_include_directories(CameraDeckSonyTest PRIVATE tests "${json}")
    return()
endif()

if(NOT APPLE)
    message(FATAL_ERROR "CameraDeckSony requires macOS.")
endif()

# use the upstream sdk checks and core library without its web server target.
unset(CAMERA_REMOTE_SDK CACHE)
add_subdirectory("${shared}/core" core)
add_library(CameraDeckController STATIC "${CMAKE_CURRENT_BINARY_DIR}/UsbController.cpp"
    "${server}/src/device/CameraDeviceRest.cpp"
    "${server}/src/device/RestPropertyParsers.cpp"
    "${json}/jsoncpp.cpp")
target_include_directories(CameraDeckController PUBLIC "${server}/src" "${json}")
target_link_libraries(CameraDeckController PUBLIC CameraRemoteCore)
add_executable(CameraDeckSony main.cpp)
target_link_libraries(CameraDeckSony PRIVATE CameraDeckController)
add_executable(CameraDeckFormatTests tests/format.cpp)
target_link_libraries(CameraDeckFormatTests PRIVATE CameraDeckController)
set_target_properties(CameraDeckSony PROPERTIES
    BUILD_WITH_INSTALL_RPATH TRUE INSTALL_RPATH "@executable_path")

set(lib "${shared}/sdk/lib")
set(cv "${shared}/opencv/Darwin/Release/macos/bin")
install(TARGETS CameraDeckSony RUNTIME DESTINATION .)
install(FILES
    "${lib}/libCr_Core.dylib"
    "${lib}/libmonitor_protocol.dylib"
    "${lib}/libmonitor_protocol_pf.dylib"
    "${cv}/libopencv_core.408.dylib"
    "${cv}/libopencv_highgui.408.dylib"
    "${cv}/libopencv_imgcodecs.408.dylib"
    "${cv}/libopencv_imgproc.408.dylib"
    DESTINATION .)
install(FILES
    "${lib}/CrAdapter/libCr_PTP_USB.dylib"
    "${lib}/CrAdapter/libusb-1.0.0.dylib"
    DESTINATION Contents/Frameworks/CrAdapter)
install(FILES "${ALPHA_SDK_API}/LICENSE" DESTINATION . RENAME LICENSE-alpha-sdk-api)
install(FILES "${json}/LICENSE" DESTINATION . RENAME LICENSE-jsoncpp)
