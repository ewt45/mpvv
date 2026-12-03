#define _POSIX_C_SOURCE 200809L

#include "aurampv_ffmpeg.h"

#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/dict.h>
#include <libavutil/error.h>
#include <libavutil/imgutils.h>
#include <libavutil/mathematics.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>

#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct AurampvFfmpegTask {
  atomic_int state;
  atomic_int progress_per_mille;
  atomic_int cancel_requested;
  pthread_mutex_t lock;
  char last_log[512];
  char error_msg[1024];
};

static const char* kLicenseSummary =
    "AuraMPV FFmpeg C-API FFI Core\n"
    "- FFmpeg (libavformat/libavcodec/libavfilter/libswscale/libswresample/libavutil): "
    "LGPL-2.1+ / LGPL-3.0 (--enable-version3 --disable-gpl --disable-nonfree "
    "--disable-programs --disable-doc --disable-shared --enable-static)\n"
    "- SVT-AV1 (libsvtav1): BSD-3-Clause Clear\n"
    "- dav1d (libdav1d): BSD-2-Clause\n"
    "- zlib: Zlib License\n"
    "Host App License: GNU General Public License v3.0 (GPL-3.0)";

static void task_set_log(AurampvFfmpegTask* task, const char* fmt, ...) {
  if (!task || !fmt) return;
  va_list ap;
  pthread_mutex_lock(&task->lock);
  va_start(ap, fmt);
  vsnprintf(task->last_log, sizeof(task->last_log), fmt, ap);
  va_end(ap);
  pthread_mutex_unlock(&task->lock);
}

static void task_set_error(AurampvFfmpegTask* task, const char* fmt, ...) {
  if (!task || !fmt) return;
  va_list ap;
  pthread_mutex_lock(&task->lock);
  va_start(ap, fmt);
  vsnprintf(task->error_msg, sizeof(task->error_msg), fmt, ap);
  va_end(ap);
  snprintf(task->last_log, sizeof(task->last_log), "%s", task->error_msg);
  pthread_mutex_unlock(&task->lock);
}

static void task_set_ffmpeg_error(AurampvFfmpegTask* task,
                                  const char* prefix,
                                  int errnum) {
  char errbuf[256] = {0};
  av_strerror(errnum, errbuf, sizeof(errbuf));
  task_set_error(task, "%s: %s (%d)", prefix, errbuf, errnum);
}

static int task_interrupt_cb(void* opaque) {
  AurampvFfmpegTask* task = (AurampvFfmpegTask*)opaque;
  if (!task) return 0;
  return atomic_load(&task->cancel_requested) ? 1 : 0;
}

static void task_update_progress(AurampvFfmpegTask* task,
                                 int64_t current_us,
                                 int64_t start_us,
                                 int64_t duration_us) {
  if (!task || duration_us <= 0) return;
  int64_t elapsed = current_us - start_us;
  if (elapsed < 0) elapsed = 0;
  int64_t per_mille = (elapsed * 990) / duration_us;
  if (per_mille > 990) per_mille = 990;
  if (per_mille < 0) per_mille = 0;
  atomic_store(&task->progress_per_mille, (int)per_mille);
}

static int build_video_filter_spec(const AurampvClipParams* params,
                                   int src_w,
                                   int src_h,
                                   char* out_buf,
                                   size_t out_buf_size) {
  if (!params || !out_buf || out_buf_size == 0) return -1;
  out_buf[0] = '\0';

  int crop_left = params->crop_left > 0 ? params->crop_left : 0;
  int crop_right = params->crop_right > 0 ? params->crop_right : 0;
  int crop_top = params->crop_top > 0 ? params->crop_top : 0;
  int crop_bottom = params->crop_bottom > 0 ? params->crop_bottom : 0;

  int has_crop =
      (crop_left > 0 || crop_right > 0 || crop_top > 0 || crop_bottom > 0);
  int eff_src_w = src_w > 0 ? src_w : params->source_width;
  int eff_src_h = src_h > 0 ? src_h : params->source_height;
  if (eff_src_w <= 0 || eff_src_h <= 0) return -1;

  int tw = params->target_width;
  int th = params->target_height;
  int both_auto = (tw == -2 && th == -2);
  if (!both_auto) {
    if ((tw <= 0 && tw != -2) || (th <= 0 && th != -2)) {
      return -1;
    }
  }

  int base_w = eff_src_w;
  int base_h = eff_src_h;
  char chain[1024] = {0};
  size_t pos = 0;

  if (has_crop) {
    int cropped_w = eff_src_w - crop_left - crop_right;
    int cropped_h = eff_src_h - crop_top - crop_bottom;
    if (cropped_w <= 0 || cropped_h <= 0) {
      return -1;
    }
    if (both_auto && (params->format == AURAMPV_FORMAT_COMPRESS ||
                      params->format == AURAMPV_FORMAT_AVIF)) {
      if (cropped_w > 1 && (cropped_w & 1)) cropped_w &= ~1;
      if (cropped_h > 1 && (cropped_h & 1)) cropped_h &= ~1;
    }
    int n = snprintf(chain + pos, sizeof(chain) - pos, "crop=%d:%d:%d:%d",
                     cropped_w, cropped_h, crop_left, crop_top);
    if (n < 0 || (size_t)n >= sizeof(chain) - pos) return -1;
    pos += (size_t)n;
    base_w = cropped_w;
    base_h = cropped_h;
  }

  if (!both_auto) {
    int out_w = tw;
    int out_h = th;
    if (params->format == AURAMPV_FORMAT_COMPRESS ||
        params->format == AURAMPV_FORMAT_AVIF) {
      if (out_w > 1 && (out_w & 1)) out_w &= ~1;
      if (out_h > 1 && (out_h & 1)) out_h &= ~1;
    }
    if (out_w != base_w || out_h != base_h) {
      int n = snprintf(chain + pos, sizeof(chain) - pos,
                       "%sscale=%d:%d:flags=lanczos", pos > 0 ? "," : "", out_w,
                       out_h);
      if (n < 0 || (size_t)n >= sizeof(chain) - pos) return -1;
      pos += (size_t)n;
    }
  }

  if (params->format == AURAMPV_FORMAT_GIF) {
    int n = snprintf(
        chain + pos, sizeof(chain) - pos,
        "%ssplit[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5",
        pos > 0 ? "," : "");
    if (n < 0 || (size_t)n >= sizeof(chain) - pos) return -1;
    pos += (size_t)n;
  } else {
    int n = snprintf(chain + pos, sizeof(chain) - pos, "%sformat=yuv420p",
                     pos > 0 ? "," : "");
    if (n < 0 || (size_t)n >= sizeof(chain) - pos) return -1;
    pos += (size_t)n;
  }

  snprintf(out_buf, out_buf_size, "%s", chain);
  return 0;
}

static int init_video_filter_graph(AVFilterGraph** out_graph,
                                   AVFilterContext** out_src,
                                   AVFilterContext** out_sink,
                                   AVCodecContext* dec_ctx,
                                   AVRational time_base,
                                   AVRational frame_rate,
                                   const char* filter_descr,
                                   enum AVPixelFormat target_pix_fmt) {
  int ret = 0;
  AVFilterGraph* graph = avfilter_graph_alloc();
  AVFilterInOut* outputs = NULL;
  AVFilterInOut* inputs = NULL;
  AVFilterContext* buffersrc_ctx = NULL;
  AVFilterContext* buffersink_ctx = NULL;

  if (!graph) return AVERROR(ENOMEM);

  const AVFilter* buffersrc = avfilter_get_by_name("buffer");
  const AVFilter* buffersink = avfilter_get_by_name("buffersink");
  if (!buffersrc || !buffersink) {
    ret = AVERROR_FILTER_NOT_FOUND;
    goto fail;
  }

  AVRational sar = dec_ctx->sample_aspect_ratio;
  if (sar.num <= 0 || sar.den <= 0) {
    sar = (AVRational){1, 1};
  }
  AVRational eff_fr = frame_rate;
  if (eff_fr.num <= 0 || eff_fr.den <= 0) {
    eff_fr = (AVRational){30, 1};
  }

  char args[512];
  snprintf(args, sizeof(args),
           "video_size=%dx%d:pix_fmt=%d:time_base=%d/%d:pixel_aspect=%d/%d:frame_rate=%d/%d",
           dec_ctx->width, dec_ctx->height, dec_ctx->pix_fmt,
           time_base.num, time_base.den, sar.num, sar.den,
           eff_fr.num, eff_fr.den);

  ret = avfilter_graph_create_filter(&buffersrc_ctx, buffersrc, "in", args, NULL,
                                     graph);
  if (ret < 0) goto fail;

  buffersink_ctx = avfilter_graph_alloc_filter(graph, buffersink, "out");
  if (!buffersink_ctx) {
    ret = AVERROR(ENOMEM);
    goto fail;
  }

  ret = av_opt_set_array(buffersink_ctx, "pixel_formats",
                         AV_OPT_SEARCH_CHILDREN | AV_OPT_ARRAY_REPLACE,
                         0, 1, AV_OPT_TYPE_PIXEL_FMT, &target_pix_fmt);
  if (ret < 0) goto fail;

  ret = avfilter_init_dict(buffersink_ctx, NULL);
  if (ret < 0) goto fail;

  outputs = avfilter_inout_alloc();
  inputs = avfilter_inout_alloc();
  if (!outputs || !inputs) {
    ret = AVERROR(ENOMEM);
    goto fail;
  }

  outputs->name = av_strdup("in");
  outputs->filter_ctx = buffersrc_ctx;
  outputs->pad_idx = 0;
  outputs->next = NULL;

  inputs->name = av_strdup("out");
  inputs->filter_ctx = buffersink_ctx;
  inputs->pad_idx = 0;
  inputs->next = NULL;

  ret = avfilter_graph_parse_ptr(graph, filter_descr, &inputs, &outputs, NULL);
  if (ret < 0) goto fail;

  ret = avfilter_graph_config(graph, NULL);
  if (ret < 0) goto fail;

  avfilter_inout_free(&inputs);
  avfilter_inout_free(&outputs);

  *out_graph = graph;
  *out_src = buffersrc_ctx;
  *out_sink = buffersink_ctx;
  return 0;

fail:
  avfilter_inout_free(&inputs);
  avfilter_inout_free(&outputs);
  avfilter_graph_free(&graph);
  return ret;
}

static int flush_encoder_packets(AurampvFfmpegTask* task,
                                 AVFormatContext* out_fmt,
                                 AVCodecContext* enc_ctx,
                                 AVStream* out_st,
                                 AVPacket* out_pkt,
                                 int64_t* last_dts) {
  int ret = 0;
  while (1) {
    if (atomic_load(&task->cancel_requested)) {
      return AVERROR_EXIT;
    }
    ret = avcodec_receive_packet(enc_ctx, out_pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
      return 0;
    }
    if (ret < 0) {
      return ret;
    }

    av_packet_rescale_ts(out_pkt, enc_ctx->time_base, out_st->time_base);
    out_pkt->stream_index = out_st->index;

    if (out_pkt->dts != AV_NOPTS_VALUE) {
      if (*last_dts != AV_NOPTS_VALUE && out_pkt->dts <= *last_dts) {
        out_pkt->dts = *last_dts + 1;
      }
      if (out_pkt->pts != AV_NOPTS_VALUE && out_pkt->pts < out_pkt->dts) {
        out_pkt->pts = out_pkt->dts;
      }
      *last_dts = out_pkt->dts;
    }

    ret = av_interleaved_write_frame(out_fmt, out_pkt);
    av_packet_unref(out_pkt);
    if (ret < 0) {
      return ret;
    }
  }
}

static int execute_lossless_copy(AurampvFfmpegTask* task,
                                 const AurampvClipParams* params,
                                 AVFormatContext* in_fmt) {
  int ret = 0;
  AVFormatContext* out_fmt = NULL;
  AVPacket* pkt = NULL;
  int* stream_map = NULL;
  int64_t* last_dts = NULL;
  int64_t* last_pts = NULL;
  int nb_streams = (int)in_fmt->nb_streams;
  int primary_video_idx =
      av_find_best_stream(in_fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (primary_video_idx >= 0 &&
      (in_fmt->streams[primary_video_idx]->disposition &
       AV_DISPOSITION_ATTACHED_PIC)) {
    primary_video_idx = -1;
    for (int i = 0; i < nb_streams; i++) {
      AVStream* st = in_fmt->streams[i];
      if (st->codecpar->codec_type == AVMEDIA_TYPE_VIDEO &&
          !(st->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
        primary_video_idx = i;
        break;
      }
    }
  }
  int64_t duration_us = params->end_us - params->start_us;
  int64_t base_ts_us = AV_NOPTS_VALUE;
  int trailer_needed = 0;

  if (nb_streams <= 0) {
    task_set_error(task, "输入文件不包含任何有效媒体流");
    return -1;
  }

  stream_map = av_calloc((size_t)nb_streams, sizeof(int));
  last_dts = av_calloc((size_t)nb_streams, sizeof(int64_t));
  last_pts = av_calloc((size_t)nb_streams, sizeof(int64_t));
  pkt = av_packet_alloc();
  if (!stream_map || !last_dts || !last_pts || !pkt) {
    ret = AVERROR(ENOMEM);
    task_set_ffmpeg_error(task, "分配无损复制缓冲区失败", ret);
    goto cleanup;
  }

  for (int i = 0; i < nb_streams; i++) {
    stream_map[i] = -1;
    last_dts[i] = AV_NOPTS_VALUE;
    last_pts[i] = AV_NOPTS_VALUE;
  }

  ret = avformat_alloc_output_context2(&out_fmt, NULL, "matroska",
                                       params->output_path);
  if (ret < 0 || !out_fmt) {
    task_set_ffmpeg_error(task, "创建 MKV 输出上下文失败",
                          ret < 0 ? ret : AVERROR_UNKNOWN);
    goto cleanup;
  }

  int out_idx = 0;
  for (int i = 0; i < nb_streams; i++) {
    AVStream* in_st = in_fmt->streams[i];
    enum AVMediaType mtype = in_st->codecpar->codec_type;
    if (mtype != AVMEDIA_TYPE_VIDEO && mtype != AVMEDIA_TYPE_AUDIO &&
        mtype != AVMEDIA_TYPE_SUBTITLE) {
      continue;
    }
    if (mtype == AVMEDIA_TYPE_VIDEO &&
        (in_st->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
      continue;
    }
    AVStream* out_st = avformat_new_stream(out_fmt, NULL);
    if (!out_st) {
      ret = AVERROR(ENOMEM);
      task_set_ffmpeg_error(task, "创建输出流失败", ret);
      goto cleanup;
    }
    ret = avcodec_parameters_copy(out_st->codecpar, in_st->codecpar);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "复制流编码参数失败", ret);
      goto cleanup;
    }
    out_st->codecpar->codec_tag = 0;
    out_st->time_base = in_st->time_base;
    stream_map[i] = out_idx++;
  }

  if (out_idx == 0) {
    ret = AVERROR_STREAM_NOT_FOUND;
    task_set_error(task, "未找到可无损复制的视频、音频或字幕流");
    goto cleanup;
  }

  if (!(out_fmt->oformat->flags & AVFMT_NOFILE)) {
    ret = avio_open(&out_fmt->pb, params->output_path, AVIO_FLAG_WRITE);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "无法打开输出文件", ret);
      goto cleanup;
    }
  }

  ret = avformat_write_header(out_fmt, NULL);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "写入 MKV 文件头失败", ret);
    goto cleanup;
  }
  trailer_needed = 1;

  if (params->start_us > 0) {
    ret = av_seek_frame(in_fmt, -1, params->start_us, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "定位输入起点失败", ret);
      goto cleanup;
    }
  }

  task_set_log(task, "正在无损流复制 (MKV)...");

  while (1) {
    if (atomic_load(&task->cancel_requested)) {
      ret = AVERROR_EXIT;
      goto cleanup;
    }

    ret = av_read_frame(in_fmt, pkt);
    if (ret == AVERROR_EOF) {
      ret = 0;
      break;
    }
    if (ret < 0) {
      if (atomic_load(&task->cancel_requested) || ret == AVERROR_EXIT) {
        ret = AVERROR_EXIT;
        goto cleanup;
      }
      task_set_ffmpeg_error(task, "读取媒体数据包失败", ret);
      goto cleanup;
    }

    int in_idx = pkt->stream_index;
    if (in_idx < 0 || in_idx >= nb_streams || stream_map[in_idx] < 0) {
      av_packet_unref(pkt);
      continue;
    }

    AVStream* in_st = in_fmt->streams[in_idx];
    AVStream* out_st = out_fmt->streams[stream_map[in_idx]];

    int64_t raw_ts =
        pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
    if (raw_ts != AV_NOPTS_VALUE) {
      int64_t ts_us = av_rescale_q(raw_ts, in_st->time_base, AV_TIME_BASE_Q);
      if (base_ts_us == AV_NOPTS_VALUE) {
        base_ts_us = ts_us;
      }
      if (in_idx == primary_video_idx) {
        task_update_progress(task, ts_us, params->start_us, duration_us);
        if (ts_us > params->end_us) {
          av_packet_unref(pkt);
          ret = 0;
          break;
        }
      } else if (ts_us > params->end_us + 500000LL) {
        av_packet_unref(pkt);
        continue;
      }
    }

    int64_t shift_us = (base_ts_us != AV_NOPTS_VALUE) ? base_ts_us : params->start_us;
    int64_t shift_in_tb = av_rescale_q(shift_us, AV_TIME_BASE_Q, in_st->time_base);

    if (pkt->pts != AV_NOPTS_VALUE) {
      pkt->pts -= shift_in_tb;
      if (pkt->pts < 0) pkt->pts = 0;
    }
    if (pkt->dts != AV_NOPTS_VALUE) {
      pkt->dts -= shift_in_tb;
      if (pkt->dts < 0) pkt->dts = 0;
    }

    av_packet_rescale_ts(pkt, in_st->time_base, out_st->time_base);
    pkt->stream_index = stream_map[in_idx];
    pkt->pos = -1;

    if (pkt->dts != AV_NOPTS_VALUE) {
      if (last_dts[in_idx] != AV_NOPTS_VALUE && pkt->dts <= last_dts[in_idx]) {
        pkt->dts = last_dts[in_idx] + 1;
      }
      if (pkt->pts != AV_NOPTS_VALUE && pkt->pts < pkt->dts) {
        pkt->pts = pkt->dts;
      }
      last_dts[in_idx] = pkt->dts;
    } else if (pkt->pts != AV_NOPTS_VALUE) {
      if (last_pts[in_idx] != AV_NOPTS_VALUE && pkt->pts <= last_pts[in_idx]) {
        pkt->pts = last_pts[in_idx] + 1;
      }
      last_pts[in_idx] = pkt->pts;
    }

    ret = av_interleaved_write_frame(out_fmt, pkt);
    av_packet_unref(pkt);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "写入 MKV 数据包失败", ret);
      goto cleanup;
    }
  }

  if (trailer_needed) {
    ret = av_write_trailer(out_fmt);
    trailer_needed = 0;
    if (ret < 0) {
      task_set_ffmpeg_error(task, "写入 MKV 文件尾失败", ret);
      goto cleanup;
    }
  }

cleanup:
  if (out_fmt) {
    if (!(out_fmt->oformat->flags & AVFMT_NOFILE) && out_fmt->pb) {
      avio_closep(&out_fmt->pb);
    }
    avformat_free_context(out_fmt);
  }
  av_packet_free(&pkt);
  av_free(stream_map);
  av_free(last_dts);
  av_free(last_pts);
  return ret;
}

static int execute_transcode(AurampvFfmpegTask* task,
                             const AurampvClipParams* params,
                             AVFormatContext* in_fmt) {
  int ret = 0;
  int v_in_idx = -1;
  AVStream* v_in_st = NULL;
  AVCodecContext* v_dec_ctx = NULL;
  AVCodecContext* v_enc_ctx = NULL;
  AVFilterGraph* filter_graph = NULL;
  AVFilterContext* buffersrc_ctx = NULL;
  AVFilterContext* buffersink_ctx = NULL;
  AVFormatContext* out_fmt = NULL;
  AVStream* v_out_st = NULL;
  AVPacket* in_pkt = NULL;
  AVPacket* out_pkt = NULL;
  AVFrame* dec_frame = NULL;
  AVFrame* filt_frame = NULL;
  AVDictionary* mux_opts = NULL;
  int* stream_map = NULL;
  int64_t* copy_last_dts = NULL;
  int64_t* copy_last_pts = NULL;
  int nb_streams = (int)in_fmt->nb_streams;
  int trailer_needed = 0;

  const char* mux_name = NULL;
  enum AVPixelFormat target_pix_fmt = AV_PIX_FMT_YUV420P;
  int copy_other_streams = 0;

  switch (params->format) {
    case AURAMPV_FORMAT_COMPRESS:
      mux_name = "matroska";
      target_pix_fmt = AV_PIX_FMT_YUV420P;
      copy_other_streams = 1;
      break;
    case AURAMPV_FORMAT_GIF:
      mux_name = "gif";
      target_pix_fmt = AV_PIX_FMT_PAL8;
      copy_other_streams = 0;
      break;
    case AURAMPV_FORMAT_AVIF:
      mux_name = "avif";
      target_pix_fmt = AV_PIX_FMT_YUV420P;
      copy_other_streams = 0;
      break;
    default:
      task_set_error(task, "不支持的导出格式: %d", params->format);
      return -1;
  }

  v_in_idx = av_find_best_stream(in_fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (v_in_idx < 0) {
    task_set_error(task, "输入文件不包含可用的视频流");
    return -1;
  }
  v_in_st = in_fmt->streams[v_in_idx];

  const AVCodec* v_dec = avcodec_find_decoder(v_in_st->codecpar->codec_id);
  if (!v_dec) {
    task_set_error(task, "未找到对应的视频解码器 (codec_id=%d)",
                   v_in_st->codecpar->codec_id);
    return -1;
  }
  v_dec_ctx = avcodec_alloc_context3(v_dec);
  if (!v_dec_ctx) {
    ret = AVERROR(ENOMEM);
    task_set_ffmpeg_error(task, "分配视频解码上下文失败", ret);
    goto cleanup;
  }
  ret = avcodec_parameters_to_context(v_dec_ctx, v_in_st->codecpar);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "复制视频解码参数失败", ret);
    goto cleanup;
  }
  ret = avcodec_open2(v_dec_ctx, v_dec, NULL);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "打开视频解码器失败", ret);
    goto cleanup;
  }

  char filter_descr[1024];
  if (build_video_filter_spec(params, v_dec_ctx->width, v_dec_ctx->height,
                              filter_descr, sizeof(filter_descr)) < 0) {
    task_set_error(task, "视频裁剪或缩放参数无效");
    ret = AVERROR(EINVAL);
    goto cleanup;
  }

  AVRational guessed_fr = av_guess_frame_rate(in_fmt, v_in_st, NULL);
  if (guessed_fr.num <= 0 || guessed_fr.den <= 0) {
    guessed_fr = (AVRational){30, 1};
  }

  ret = init_video_filter_graph(&filter_graph, &buffersrc_ctx, &buffersink_ctx,
                                v_dec_ctx, v_in_st->time_base, guessed_fr,
                                filter_descr, target_pix_fmt);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "初始化视频滤镜链失败", ret);
    goto cleanup;
  }

  ret = avformat_alloc_output_context2(&out_fmt, NULL, mux_name,
                                       params->output_path);
  if (ret < 0 || !out_fmt) {
    task_set_ffmpeg_error(task, "创建输出封装上下文失败",
                          ret < 0 ? ret : AVERROR_UNKNOWN);
    goto cleanup;
  }

  const AVCodec* v_enc = NULL;
  if (params->format == AURAMPV_FORMAT_GIF) {
    v_enc = avcodec_find_encoder(AV_CODEC_ID_GIF);
  } else {
    v_enc = avcodec_find_encoder_by_name("libsvtav1");
    if (!v_enc) {
      v_enc = avcodec_find_encoder(AV_CODEC_ID_AV1);
    }
  }
  if (!v_enc) {
    task_set_error(task,
                   params->format == AURAMPV_FORMAT_GIF
                       ? "未找到内置 GIF 编码器"
                       : "未找到 libsvtav1 / AV1 编码器");
    ret = AVERROR_ENCODER_NOT_FOUND;
    goto cleanup;
  }

  v_enc_ctx = avcodec_alloc_context3(v_enc);
  if (!v_enc_ctx) {
    ret = AVERROR(ENOMEM);
    task_set_ffmpeg_error(task, "分配视频编码上下文失败", ret);
    goto cleanup;
  }

  v_enc_ctx->width = av_buffersink_get_w(buffersink_ctx);
  v_enc_ctx->height = av_buffersink_get_h(buffersink_ctx);
  v_enc_ctx->pix_fmt = (enum AVPixelFormat)av_buffersink_get_format(buffersink_ctx);
  v_enc_ctx->time_base = av_buffersink_get_time_base(buffersink_ctx);
  v_enc_ctx->framerate = guessed_fr;
  v_enc_ctx->sample_aspect_ratio =
      av_buffersink_get_sample_aspect_ratio(buffersink_ctx);

  if (out_fmt->oformat->flags & AVFMT_GLOBALHEADER) {
    v_enc_ctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  }

  if (params->format == AURAMPV_FORMAT_COMPRESS ||
      params->format == AURAMPV_FORMAT_AVIF) {
    int crf = params->crf;
    if (crf < 18) crf = 18;
    if (crf > 63) crf = 63;
    int preset = params->preset;
    if (preset < 4 || preset > 10) preset = 6;
    char crf_str[16];
    char preset_str[16];
    snprintf(crf_str, sizeof(crf_str), "%d", crf);
    snprintf(preset_str, sizeof(preset_str), "%d", preset);
    av_opt_set(v_enc_ctx->priv_data, "preset", preset_str, 0);
    av_opt_set(v_enc_ctx->priv_data, "crf", crf_str, 0);

    if (params->video_enc_threads > 0) {
      char svt_params[64];
      v_enc_ctx->thread_count = params->video_enc_threads;
      snprintf(svt_params, sizeof(svt_params), "lp=%d",
               params->video_enc_threads);
      av_opt_set(v_enc_ctx->priv_data, "svtav1-params", svt_params, 0);
    }
  }

  ret = avcodec_open2(v_enc_ctx, v_enc, NULL);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "打开视频编码器失败", ret);
    goto cleanup;
  }

  if (copy_other_streams) {
    stream_map = av_calloc((size_t)nb_streams, sizeof(int));
    copy_last_dts = av_calloc((size_t)nb_streams, sizeof(int64_t));
    copy_last_pts = av_calloc((size_t)nb_streams, sizeof(int64_t));
    if (!stream_map || !copy_last_dts || !copy_last_pts) {
      ret = AVERROR(ENOMEM);
      task_set_ffmpeg_error(task, "分配流映射缓冲区失败", ret);
      goto cleanup;
    }
    for (int i = 0; i < nb_streams; i++) {
      stream_map[i] = -1;
      copy_last_dts[i] = AV_NOPTS_VALUE;
      copy_last_pts[i] = AV_NOPTS_VALUE;
    }

    av_dict_copy(&out_fmt->metadata, in_fmt->metadata, 0);

    for (int i = 0; i < nb_streams; i++) {
      AVStream* in_st = in_fmt->streams[i];
      if (i == v_in_idx) {
        v_out_st = avformat_new_stream(out_fmt, NULL);
        if (!v_out_st) {
          ret = AVERROR(ENOMEM);
          task_set_ffmpeg_error(task, "创建输出视频流失败", ret);
          goto cleanup;
        }
        ret = avcodec_parameters_from_context(v_out_st->codecpar, v_enc_ctx);
        if (ret < 0) {
          task_set_ffmpeg_error(task, "写入视频编码参数失败", ret);
          goto cleanup;
        }
        v_out_st->time_base = v_enc_ctx->time_base;
        v_out_st->avg_frame_rate = guessed_fr;
        v_out_st->disposition = in_st->disposition;
        av_dict_copy(&v_out_st->metadata, in_st->metadata, 0);
        stream_map[i] = v_out_st->index;
      } else {
        enum AVMediaType mtype = in_st->codecpar->codec_type;
        if (mtype != AVMEDIA_TYPE_VIDEO && mtype != AVMEDIA_TYPE_AUDIO &&
            mtype != AVMEDIA_TYPE_SUBTITLE && mtype != AVMEDIA_TYPE_ATTACHMENT) {
          continue;
        }
        if (mtype != AVMEDIA_TYPE_ATTACHMENT &&
            (in_st->codecpar->codec_id == AV_CODEC_ID_NONE ||
             avformat_query_codec(out_fmt->oformat, in_st->codecpar->codec_id,
                                  FF_COMPLIANCE_NORMAL) == 0)) {
          continue;
        }
        AVStream* out_st = avformat_new_stream(out_fmt, NULL);
        if (!out_st) {
          ret = AVERROR(ENOMEM);
          task_set_ffmpeg_error(task, "创建复制输出流失败", ret);
          goto cleanup;
        }
        ret = avcodec_parameters_copy(out_st->codecpar, in_st->codecpar);
        if (ret < 0) {
          task_set_ffmpeg_error(task, "复制流编码参数失败", ret);
          goto cleanup;
        }
        out_st->codecpar->codec_tag = 0;
        out_st->time_base = in_st->time_base;
        out_st->disposition = in_st->disposition;
        av_dict_copy(&out_st->metadata, in_st->metadata, 0);
        stream_map[i] = out_st->index;
      }
    }
  } else {
    v_out_st = avformat_new_stream(out_fmt, NULL);
    if (!v_out_st) {
      ret = AVERROR(ENOMEM);
      task_set_ffmpeg_error(task, "创建输出视频流失败", ret);
      goto cleanup;
    }
    ret = avcodec_parameters_from_context(v_out_st->codecpar, v_enc_ctx);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "写入视频编码参数失败", ret);
      goto cleanup;
    }
    v_out_st->time_base = v_enc_ctx->time_base;
    v_out_st->avg_frame_rate = guessed_fr;
  }

  if (params->format == AURAMPV_FORMAT_GIF) {
    av_dict_set(&mux_opts, "loop", "0", 0);
  }

  if (!(out_fmt->oformat->flags & AVFMT_NOFILE)) {
    ret = avio_open(&out_fmt->pb, params->output_path, AVIO_FLAG_WRITE);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "无法打开输出文件", ret);
      goto cleanup;
    }
  }

  ret = avformat_write_header(out_fmt, &mux_opts);
  av_dict_free(&mux_opts);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "写入输出文件头失败", ret);
    goto cleanup;
  }
  trailer_needed = 1;

  if (params->start_us > 0) {
    ret = av_seek_frame(in_fmt, -1, params->start_us, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "定位输入起点失败", ret);
      goto cleanup;
    }
    avcodec_flush_buffers(v_dec_ctx);
  }

  in_pkt = av_packet_alloc();
  out_pkt = av_packet_alloc();
  dec_frame = av_frame_alloc();
  filt_frame = av_frame_alloc();
  if (!in_pkt || !out_pkt || !dec_frame || !filt_frame) {
    ret = AVERROR(ENOMEM);
    task_set_ffmpeg_error(task, "分配转码帧缓冲失败", ret);
    goto cleanup;
  }

  int64_t duration_us = params->end_us - params->start_us;
  int64_t last_v_pts = AV_NOPTS_VALUE;
  int64_t last_v_dts = AV_NOPTS_VALUE;
  int video_done = 0;

  task_set_log(task,
               params->format == AURAMPV_FORMAT_GIF
                   ? "正在渲染调色板并编码 GIF..."
                   : (params->format == AURAMPV_FORMAT_AVIF
                          ? "正在使用 libsvtav1 编码 AVIF..."
                          : "正在使用 libsvtav1 转码压缩并封装为 MKV..."));

  while (1) {
    if (atomic_load(&task->cancel_requested)) {
      ret = AVERROR_EXIT;
      goto cleanup;
    }

    ret = av_read_frame(in_fmt, in_pkt);
    if (ret == AVERROR_EOF) {
      ret = 0;
      break;
    }
    if (ret < 0) {
      if (atomic_load(&task->cancel_requested) || ret == AVERROR_EXIT) {
        ret = AVERROR_EXIT;
        goto cleanup;
      }
      task_set_ffmpeg_error(task, "读取输入媒体包失败", ret);
      goto cleanup;
    }

    int in_idx = in_pkt->stream_index;
    if (in_idx == v_in_idx) {
      if (video_done) {
        int64_t raw_ts =
            in_pkt->pts != AV_NOPTS_VALUE ? in_pkt->pts : in_pkt->dts;
        int past_end = !copy_other_streams;
        if (!past_end && raw_ts != AV_NOPTS_VALUE) {
          int64_t ts_us = av_rescale_q(raw_ts, v_in_st->time_base, AV_TIME_BASE_Q);
          if (ts_us > params->end_us + 1000000LL) {
            past_end = 1;
          }
        }
        av_packet_unref(in_pkt);
        if (past_end) {
          ret = 0;
          break;
        }
        continue;
      }

      ret = avcodec_send_packet(v_dec_ctx, in_pkt);
      av_packet_unref(in_pkt);
      if (ret < 0) {
        task_set_ffmpeg_error(task, "发送视频包至解码器失败", ret);
        goto cleanup;
      }

      while (1) {
        ret = avcodec_receive_frame(v_dec_ctx, dec_frame);
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
          ret = 0;
          break;
        }
        if (ret < 0) {
          task_set_ffmpeg_error(task, "视频解码失败", ret);
          goto cleanup;
        }

        int64_t raw_pts = dec_frame->pts != AV_NOPTS_VALUE
            ? dec_frame->pts
            : dec_frame->best_effort_timestamp;
        int64_t frame_us = raw_pts != AV_NOPTS_VALUE
            ? av_rescale_q(raw_pts, v_in_st->time_base, AV_TIME_BASE_Q)
            : params->start_us;

        if (frame_us < params->start_us) {
          av_frame_unref(dec_frame);
          continue;
        }
        if (frame_us > params->end_us) {
          av_frame_unref(dec_frame);
          video_done = 1;
          break;
        }

        task_update_progress(task, frame_us, params->start_us, duration_us);
        dec_frame->pts = av_rescale_q(frame_us - params->start_us,
                                      AV_TIME_BASE_Q, v_in_st->time_base);

        ret = av_buffersrc_add_frame_flags(buffersrc_ctx, dec_frame,
                                           AV_BUFFERSRC_FLAG_KEEP_REF);
        av_frame_unref(dec_frame);
        if (ret < 0) {
          task_set_ffmpeg_error(task, "向滤镜链写入视频帧失败", ret);
          goto cleanup;
        }

        while (1) {
          ret = av_buffersink_get_frame(buffersink_ctx, filt_frame);
          if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
            ret = 0;
            break;
          }
          if (ret < 0) {
            task_set_ffmpeg_error(task, "从滤镜链读取视频帧失败", ret);
            goto cleanup;
          }

          if (filt_frame->pts == AV_NOPTS_VALUE) {
            filt_frame->pts = (last_v_pts == AV_NOPTS_VALUE) ? 0 : (last_v_pts + 1);
          } else if (last_v_pts != AV_NOPTS_VALUE && filt_frame->pts <= last_v_pts) {
            filt_frame->pts = last_v_pts + 1;
          }
          last_v_pts = filt_frame->pts;
          filt_frame->pict_type = AV_PICTURE_TYPE_NONE;

          ret = avcodec_send_frame(v_enc_ctx, filt_frame);
          av_frame_unref(filt_frame);
          if (ret < 0) {
            task_set_ffmpeg_error(task, "向视频编码器提交帧失败", ret);
            goto cleanup;
          }

          ret = flush_encoder_packets(task, out_fmt, v_enc_ctx, v_out_st,
                                      out_pkt, &last_v_dts);
          if (ret < 0) {
            if (ret != AVERROR_EXIT) {
              task_set_ffmpeg_error(task, "写入视频编码包失败", ret);
            }
            goto cleanup;
          }
        }
      }

      if (!copy_other_streams && video_done) {
        ret = 0;
        break;
      }
    } else if (copy_other_streams && in_idx >= 0 && in_idx < nb_streams &&
               stream_map[in_idx] >= 0) {
      AVStream* in_st = in_fmt->streams[in_idx];
      AVStream* out_st = out_fmt->streams[stream_map[in_idx]];
      enum AVMediaType mtype = in_st->codecpar->codec_type;

      int64_t raw_ts =
          in_pkt->pts != AV_NOPTS_VALUE ? in_pkt->pts : in_pkt->dts;
      if (raw_ts != AV_NOPTS_VALUE) {
        int64_t ts_us = av_rescale_q(raw_ts, in_st->time_base, AV_TIME_BASE_Q);
        if (video_done &&
            (mtype == AVMEDIA_TYPE_AUDIO || mtype == AVMEDIA_TYPE_VIDEO) &&
            ts_us > params->end_us + 1000000LL) {
          av_packet_unref(in_pkt);
          ret = 0;
          break;
        }

        if (mtype == AVMEDIA_TYPE_SUBTITLE) {
          int64_t dur_us = in_pkt->duration > 0
              ? av_rescale_q(in_pkt->duration, in_st->time_base, AV_TIME_BASE_Q)
              : 0;
          if (ts_us > params->end_us) {
            av_packet_unref(in_pkt);
            continue;
          }
          if (ts_us < params->start_us) {
            if (dur_us > 0 && ts_us + dur_us > params->start_us) {
              int64_t new_end_us = ts_us + dur_us;
              if (new_end_us > params->end_us) new_end_us = params->end_us;
              int64_t new_dur_us = new_end_us - params->start_us;
              in_pkt->pts = av_rescale_q(params->start_us, AV_TIME_BASE_Q,
                                         in_st->time_base);
              in_pkt->dts = in_pkt->pts;
              in_pkt->duration = av_rescale_q(new_dur_us, AV_TIME_BASE_Q,
                                              in_st->time_base);
            } else {
              av_packet_unref(in_pkt);
              continue;
            }
          } else if (dur_us > 0 && ts_us + dur_us > params->end_us) {
            int64_t clamped_dur_us = params->end_us - ts_us;
            in_pkt->duration = av_rescale_q(clamped_dur_us, AV_TIME_BASE_Q,
                                            in_st->time_base);
          }
        } else {
          if (ts_us < params->start_us || ts_us > params->end_us) {
            av_packet_unref(in_pkt);
            continue;
          }
        }
      }

      int64_t shift_in_tb =
          av_rescale_q(params->start_us, AV_TIME_BASE_Q, in_st->time_base);
      if (in_pkt->pts != AV_NOPTS_VALUE) {
        in_pkt->pts -= shift_in_tb;
        if (in_pkt->pts < 0) in_pkt->pts = 0;
      }
      if (in_pkt->dts != AV_NOPTS_VALUE) {
        in_pkt->dts -= shift_in_tb;
        if (in_pkt->dts < 0) in_pkt->dts = 0;
      }

      av_packet_rescale_ts(in_pkt, in_st->time_base, out_st->time_base);
      in_pkt->stream_index = stream_map[in_idx];
      in_pkt->pos = -1;

      if (in_pkt->dts != AV_NOPTS_VALUE) {
        if (copy_last_dts[in_idx] != AV_NOPTS_VALUE &&
            in_pkt->dts <= copy_last_dts[in_idx]) {
          in_pkt->dts = copy_last_dts[in_idx] + 1;
        }
        if (in_pkt->pts != AV_NOPTS_VALUE && in_pkt->pts < in_pkt->dts) {
          in_pkt->pts = in_pkt->dts;
        }
        copy_last_dts[in_idx] = in_pkt->dts;
      } else if (in_pkt->pts != AV_NOPTS_VALUE) {
        if (copy_last_pts[in_idx] != AV_NOPTS_VALUE &&
            in_pkt->pts <= copy_last_pts[in_idx]) {
          in_pkt->pts = copy_last_pts[in_idx] + 1;
        }
        copy_last_pts[in_idx] = in_pkt->pts;
      }

      ret = av_interleaved_write_frame(out_fmt, in_pkt);
      av_packet_unref(in_pkt);
      if (ret < 0) {
        task_set_ffmpeg_error(task, "写入复制轨道数据包失败", ret);
        goto cleanup;
      }
    } else {
      av_packet_unref(in_pkt);
    }
  }

  /* Flush remaining frames from video decoder into filtergraph if we hit EOF */
  if (!video_done) {
    avcodec_send_packet(v_dec_ctx, NULL);
    while (avcodec_receive_frame(v_dec_ctx, dec_frame) == 0) {
      int64_t raw_pts = dec_frame->pts != AV_NOPTS_VALUE
          ? dec_frame->pts
          : dec_frame->best_effort_timestamp;
      int64_t frame_us = raw_pts != AV_NOPTS_VALUE
          ? av_rescale_q(raw_pts, v_in_st->time_base, AV_TIME_BASE_Q)
          : params->start_us;
      if (frame_us >= params->start_us && frame_us <= params->end_us) {
        dec_frame->pts = av_rescale_q(frame_us - params->start_us,
                                      AV_TIME_BASE_Q, v_in_st->time_base);
        av_buffersrc_add_frame_flags(buffersrc_ctx, dec_frame,
                                     AV_BUFFERSRC_FLAG_KEEP_REF);
      }
      av_frame_unref(dec_frame);
    }
  }

  /* Signal EOF to filtergraph (triggers GIF palettegen/paletteuse emission!) */
  ret = av_buffersrc_add_frame_flags(buffersrc_ctx, NULL, 0);
  if (ret < 0) {
    task_set_ffmpeg_error(task, "刷新视频滤镜链失败", ret);
    goto cleanup;
  }

  while (1) {
    if (atomic_load(&task->cancel_requested)) {
      ret = AVERROR_EXIT;
      goto cleanup;
    }
    ret = av_buffersink_get_frame(buffersink_ctx, filt_frame);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
      ret = 0;
      break;
    }
    if (ret < 0) {
      task_set_ffmpeg_error(task, "读取最终滤镜输出帧失败", ret);
      goto cleanup;
    }
    if (filt_frame->pts == AV_NOPTS_VALUE) {
      filt_frame->pts = (last_v_pts == AV_NOPTS_VALUE) ? 0 : (last_v_pts + 1);
    } else if (last_v_pts != AV_NOPTS_VALUE && filt_frame->pts <= last_v_pts) {
      filt_frame->pts = last_v_pts + 1;
    }
    last_v_pts = filt_frame->pts;
    filt_frame->pict_type = AV_PICTURE_TYPE_NONE;

    ret = avcodec_send_frame(v_enc_ctx, filt_frame);
    av_frame_unref(filt_frame);
    if (ret < 0) {
      task_set_ffmpeg_error(task, "提交最终视频帧至编码器失败", ret);
      goto cleanup;
    }
    ret = flush_encoder_packets(task, out_fmt, v_enc_ctx, v_out_st, out_pkt,
                                &last_v_dts);
    if (ret < 0) {
      if (ret != AVERROR_EXIT) {
        task_set_ffmpeg_error(task, "刷新视频编码输出失败", ret);
      }
      goto cleanup;
    }
  }

  /* Flush video encoder */
  ret = avcodec_send_frame(v_enc_ctx, NULL);
  if (ret < 0 && ret != AVERROR_EOF) {
    task_set_ffmpeg_error(task, "结束视频编码器失败", ret);
    goto cleanup;
  }
  ret = flush_encoder_packets(task, out_fmt, v_enc_ctx, v_out_st, out_pkt,
                              &last_v_dts);
  if (ret < 0) {
    if (ret != AVERROR_EXIT) {
      task_set_ffmpeg_error(task, "写入剩余视频编码包失败", ret);
    }
    goto cleanup;
  }

  if (trailer_needed) {
    ret = av_write_trailer(out_fmt);
    trailer_needed = 0;
    if (ret < 0) {
      task_set_ffmpeg_error(task, "写入输出文件尾失败", ret);
      goto cleanup;
    }
  }

cleanup:
  av_dict_free(&mux_opts);
  av_packet_free(&in_pkt);
  av_packet_free(&out_pkt);
  av_frame_free(&dec_frame);
  av_frame_free(&filt_frame);
  avfilter_graph_free(&filter_graph);
  avcodec_free_context(&v_dec_ctx);
  avcodec_free_context(&v_enc_ctx);
  if (out_fmt) {
    if (!(out_fmt->oformat->flags & AVFMT_NOFILE) && out_fmt->pb) {
      avio_closep(&out_fmt->pb);
    }
    avformat_free_context(out_fmt);
  }
  av_free(stream_map);
  av_free(copy_last_dts);
  av_free(copy_last_pts);
  return ret;
}

AURAMPV_EXPORT AurampvFfmpegTask* aurampv_ffmpeg_create_task(void) {
  AurampvFfmpegTask* task = (AurampvFfmpegTask*)calloc(1, sizeof(AurampvFfmpegTask));
  if (!task) return NULL;
  atomic_init(&task->state, AURAMPV_STATE_IDLE);
  atomic_init(&task->progress_per_mille, 0);
  atomic_init(&task->cancel_requested, 0);
  pthread_mutex_init(&task->lock, NULL);
  snprintf(task->last_log, sizeof(task->last_log), "FFmpeg FFI 任务已就绪");
  return task;
}

AURAMPV_EXPORT int32_t aurampv_ffmpeg_execute(AurampvFfmpegTask* task,
                                              const AurampvClipParams* params) {
  if (!task || !params || !params->input_path || !params->output_path) {
    if (task) {
      task_set_error(task, "FFmpeg 导出参数为空");
      atomic_store(&task->state, AURAMPV_STATE_ERROR);
    }
    return -1;
  }

  if (params->end_us <= params->start_us) {
    task_set_error(task, "片段结束时间必须大于开始时间");
    atomic_store(&task->state, AURAMPV_STATE_ERROR);
    return -1;
  }

  atomic_store(&task->state, AURAMPV_STATE_RUNNING);
  atomic_store(&task->progress_per_mille, 0);
  task_set_log(task, "正在打开媒体文件...");

  AVFormatContext* in_fmt = avformat_alloc_context();
  if (!in_fmt) {
    task_set_error(task, "分配输入媒体上下文失败");
    atomic_store(&task->state, AURAMPV_STATE_ERROR);
    return -1;
  }

  in_fmt->interrupt_callback.callback = task_interrupt_cb;
  in_fmt->interrupt_callback.opaque = task;

  int ret = avformat_open_input(&in_fmt, params->input_path, NULL, NULL);
  if (ret < 0) {
    if (atomic_load(&task->cancel_requested) || ret == AVERROR_EXIT) {
      atomic_store(&task->state, AURAMPV_STATE_CANCELLED);
      task_set_log(task, "已手动中止导出");
    } else {
      task_set_ffmpeg_error(task, "无法打开输入媒体文件", ret);
      atomic_store(&task->state, AURAMPV_STATE_ERROR);
    }
    avformat_free_context(in_fmt);
    return -1;
  }

  ret = avformat_find_stream_info(in_fmt, NULL);
  if (ret < 0) {
    if (atomic_load(&task->cancel_requested) || ret == AVERROR_EXIT) {
      atomic_store(&task->state, AURAMPV_STATE_CANCELLED);
      task_set_log(task, "已手动中止导出");
    } else {
      task_set_ffmpeg_error(task, "解析媒体流信息失败", ret);
      atomic_store(&task->state, AURAMPV_STATE_ERROR);
    }
    avformat_close_input(&in_fmt);
    return -1;
  }

  if (params->format == AURAMPV_FORMAT_LOSSLESS_COPY) {
    ret = execute_lossless_copy(task, params, in_fmt);
  } else {
    ret = execute_transcode(task, params, in_fmt);
  }

  avformat_close_input(&in_fmt);

  if (atomic_load(&task->cancel_requested) || ret == AVERROR_EXIT) {
    atomic_store(&task->state, AURAMPV_STATE_CANCELLED);
    task_set_log(task, "已手动中止导出");
    return -2;
  }

  if (ret < 0) {
    atomic_store(&task->state, AURAMPV_STATE_ERROR);
    return -1;
  }

  atomic_store(&task->progress_per_mille, 1000);
  atomic_store(&task->state, AURAMPV_STATE_DONE);
  task_set_log(task, "导出完成: %s", params->output_path);
  return 0;
}

AURAMPV_EXPORT void aurampv_ffmpeg_cancel(AurampvFfmpegTask* task) {
  if (!task) return;
  atomic_store(&task->cancel_requested, 1);
  task_set_log(task, "正在中止导出...");
}

AURAMPV_EXPORT int32_t aurampv_ffmpeg_get_state(AurampvFfmpegTask* task) {
  if (!task) return AURAMPV_STATE_ERROR;
  return atomic_load(&task->state);
}

AURAMPV_EXPORT int32_t aurampv_ffmpeg_get_progress_per_mille(
    AurampvFfmpegTask* task) {
  if (!task) return 0;
  return atomic_load(&task->progress_per_mille);
}

static int32_t copy_locked_string(AurampvFfmpegTask* task,
                                  const char* src,
                                  char* buffer,
                                  int32_t buffer_size) {
  if (!task || !buffer || buffer_size <= 0) return 0;
  pthread_mutex_lock(&task->lock);
  int32_t written = snprintf(buffer, (size_t)buffer_size, "%s", src);
  pthread_mutex_unlock(&task->lock);
  if (written < 0) return 0;
  return written >= buffer_size ? (buffer_size - 1) : written;
}

AURAMPV_EXPORT int32_t aurampv_ffmpeg_copy_last_log(AurampvFfmpegTask* task,
                                                    char* buffer,
                                                    int32_t buffer_size) {
  return task ? copy_locked_string(task, task->last_log, buffer, buffer_size)
              : 0;
}

AURAMPV_EXPORT int32_t aurampv_ffmpeg_copy_error(AurampvFfmpegTask* task,
                                                 char* buffer,
                                                 int32_t buffer_size) {
  return task ? copy_locked_string(task, task->error_msg, buffer, buffer_size)
              : 0;
}

AURAMPV_EXPORT const char* aurampv_ffmpeg_license_summary(void) {
  return kLicenseSummary;
}

AURAMPV_EXPORT void aurampv_ffmpeg_destroy_task(AurampvFfmpegTask* task) {
  if (!task) return;
  pthread_mutex_destroy(&task->lock);
  free(task);
}
