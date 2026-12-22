#ifndef CAMERA_WIRE_H
#define CAMERA_WIRE_H

#include <stdint.h>

typedef struct {
    int32_t status;
    uint64_t handle;
    void *bytes;
    int32_t count;
} DeckReply;

// the caller frees bytes. a handle stays valid until deck_close.
DeckReply deck_fingerprint(char *host);
DeckReply deck_open(char *host, char *guid, char *user, char *password, char *fingerprint);
DeckReply deck_read(uint64_t handle);
DeckReply deck_write(uint64_t handle, uint16_t property, void *bytes, int32_t count);
DeckReply deck_movie(uint64_t handle, uint8_t start);
DeckReply deck_frame(uint64_t handle);
void deck_close(uint64_t handle);

#endif
