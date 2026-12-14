#ifndef CACAD_RUST_BRIDGE_H
#define CACAD_RUST_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum SkCadStatusCode {
    SK_CAD_STATUS_OK = 0,
    SK_CAD_STATUS_FILE_MISSING = 1,
    SK_CAD_STATUS_PASSWORD_REQUIRED = 2,
    SK_CAD_STATUS_INVALID_PASSWORD = 3,
    SK_CAD_STATUS_UNSUPPORTED_OR_CORRUPT = 4,
    SK_CAD_STATUS_CANCELLED = 5
} SkCadStatusCode;

typedef enum SkCadPreviewFormat {
    SK_CAD_PREVIEW_NONE = 0,
    SK_CAD_PREVIEW_BMP = 1,
    SK_CAD_PREVIEW_PNG = 2
} SkCadPreviewFormat;

typedef struct SkCadLineInstance {
    float p0x;
    float p0y;
    float p1x;
    float p1y;
    uint32_t color_dark_rgba;
    uint32_t color_light_rgba;
    float length_world;
    uint16_t layer_index;
    uint16_t flags;
} SkCadLineInstance;

typedef struct SkCadTriangleVertex {
    float x;
    float y;
    uint32_t color_dark_rgba;
    uint32_t color_light_rgba;
    uint16_t layer_index;
    uint16_t flags;
} SkCadTriangleVertex;

typedef struct SkCadTileChunk {
    float min_x;
    float min_y;
    float max_x;
    float max_y;
    uint32_t line_offset;
    uint32_t line_count_lod0;
    uint32_t line_count_lod1;
    uint32_t line_count_lod2;
    uint32_t tri_offset;
    uint32_t tri_count;
} SkCadTileChunk;

typedef struct SkCadTextEntry {
    float pos_x;
    float pos_y;
    float height;
    float rotation_rad;
    float width_factor;
    uint32_t text_utf8_offset;
    uint32_t text_utf8_len;
    uint32_t color_dark_rgba;
    uint32_t color_light_rgba;
    uint16_t layer_index;
    uint8_t h_align;
    uint8_t v_align;
} SkCadTextEntry;

typedef struct SkCadLayerEntry {
    uint32_t name_utf8_offset;
    uint32_t name_utf8_len;
    uint32_t color_dark_rgba;
    uint32_t color_light_rgba;
    uint16_t layer_index;
    uint8_t default_visible;
    uint8_t pad;
} SkCadLayerEntry;

typedef struct SkCadLayoutSlice {
    double origin_x;
    double origin_y;
    float min_x;
    float min_y;
    float max_x;
    float max_y;
    uint32_t name_utf8_offset;
    uint32_t name_utf8_len;
    uint32_t chunk_offset;
    uint32_t chunk_count;
    uint32_t line_offset;
    uint32_t line_count;
    uint32_t tri_offset;
    uint32_t tri_count;
    uint32_t text_offset;
    uint32_t text_count;
    uint8_t is_model_space;
    uint8_t pad[7];
} SkCadLayoutSlice;

typedef struct SkCadOpenResult SkCadOpenResult;
typedef struct SkCadCancellation SkCadCancellation;

/* Retain the token until all opens and cancellation requests using it have returned. */
const SkCadCancellation *sk_cad_cancellation_create(void);
void sk_cad_cancellation_request(const SkCadCancellation *token);
bool sk_cad_cancellation_requested(const SkCadCancellation *token);
void sk_cad_cancellation_free(const SkCadCancellation *token);

const SkCadOpenResult *sk_cad_open_file(const char *path_utf8, const char *password_utf8);
const SkCadOpenResult *sk_cad_open_file_cancellable(const char *path_utf8, const char *password_utf8,
                                                   const SkCadCancellation *token);
SkCadStatusCode sk_cad_result_status(const SkCadOpenResult *res);
const uint8_t *sk_cad_result_error_utf8(const SkCadOpenResult *res, size_t *out_len);
const uint8_t *sk_cad_result_format_version_utf8(const SkCadOpenResult *res, size_t *out_len);
const uint8_t *sk_cad_result_preview_image_bytes(const SkCadOpenResult *res, size_t *out_len, uint8_t *out_format);
const uint8_t *sk_cad_result_string_table(const SkCadOpenResult *res, size_t *out_len);
const SkCadLayerEntry *sk_cad_result_layers(const SkCadOpenResult *res, size_t *out_count);
const SkCadLayoutSlice *sk_cad_result_layouts(const SkCadOpenResult *res, size_t *out_count);
const SkCadTileChunk *sk_cad_result_chunks(const SkCadOpenResult *res, size_t *out_count);
const SkCadLineInstance *sk_cad_result_lines(const SkCadOpenResult *res, size_t *out_count);
const SkCadTriangleVertex *sk_cad_result_triangles(const SkCadOpenResult *res, size_t *out_count);
const SkCadTextEntry *sk_cad_result_texts(const SkCadOpenResult *res, size_t *out_count);
uint32_t sk_cad_result_missing_xref_count(const SkCadOpenResult *res);
uint32_t sk_cad_result_unsupported_entity_count(const SkCadOpenResult *res);
int16_t sk_cad_result_insunits(const SkCadOpenResult *res);
void sk_cad_result_free(const SkCadOpenResult *res);

bool sk_cad_write_sample_dwg(const char *path_utf8);
bool sk_cad_write_sample_dxf(const char *path_utf8);

#ifdef __cplusplus
}
#endif

#endif /* CACAD_RUST_BRIDGE_H */
