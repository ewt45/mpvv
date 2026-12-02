#ifndef AURAMPV_FFMPEG_H
#define AURAMPV_FFMPEG_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__GNUC__) || defined(__clang__)
#define AURAMPV_EXPORT __attribute__((visibility("default")))
#else
#define AURAMPV_EXPORT
#endif

typedef enum AurampvExportFormat {
  AURAMPV_FORMAT_LOSSLESS_COPY = 0,
  /* Transcode primary video to AV1 (libsvtav1) + copy all other tracks to MKV. */
  AURAMPV_FORMAT_COMPRESS = 1,
  AURAMPV_FORMAT_GIF = 2,
  AURAMPV_FORMAT_AVIF = 3,
} AurampvExportFormat;

typedef enum AurampvTaskState {
  AURAMPV_STATE_IDLE = 0,
  AURAMPV_STATE_RUNNING = 1,
  AURAMPV_STATE_DONE = 2,
  AURAMPV_STATE_CANCELLED = 3,
  AURAMPV_STATE_ERROR = 4,
} AurampvTaskState;

typedef struct AurampvClipParams {
  const char* input_path;
  const char* output_path;
  int64_t start_us;
  int64_t end_us;
  int32_t format;
  int32_t target_width;
  int32_t target_height;
  int32_t crop_top;
  int32_t crop_bottom;
  int32_t crop_left;
  int32_t crop_right;
  int32_t source_width;
  int32_t source_height;
  int32_t crf;
  int32_t preset;
  int32_t video_enc_threads;
} AurampvClipParams;

typedef struct AurampvFfmpegTask AurampvFfmpegTask;

AURAMPV_EXPORT AurampvFfmpegTask* aurampv_ffmpeg_create_task(void);
AURAMPV_EXPORT int32_t aurampv_ffmpeg_execute(
    AurampvFfmpegTask* task,
    const AurampvClipParams* params);
AURAMPV_EXPORT void aurampv_ffmpeg_cancel(AurampvFfmpegTask* task);
AURAMPV_EXPORT int32_t aurampv_ffmpeg_get_state(AurampvFfmpegTask* task);
AURAMPV_EXPORT int32_t aurampv_ffmpeg_get_progress_per_mille(
    AurampvFfmpegTask* task);
AURAMPV_EXPORT int32_t aurampv_ffmpeg_copy_last_log(
    AurampvFfmpegTask* task,
    char* buffer,
    int32_t buffer_size);
AURAMPV_EXPORT int32_t aurampv_ffmpeg_copy_error(
    AurampvFfmpegTask* task,
    char* buffer,
    int32_t buffer_size);
AURAMPV_EXPORT const char* aurampv_ffmpeg_license_summary(void);
AURAMPV_EXPORT void aurampv_ffmpeg_destroy_task(AurampvFfmpegTask* task);

#ifdef __cplusplus
}
#endif

#endif  // AURAMPV_FFMPEG_H
