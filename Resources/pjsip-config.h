#ifndef SIPDESK_PJSIP_CONFIG_H
#define SIPDESK_PJSIP_CONFIG_H

#define PJ_HAS_SSL_SOCK 1
#define PJ_HAS_IPV6 1
#define PJ_SSL_SOCK_IMP PJ_SSL_SOCK_IMP_APPLE
#define PJMEDIA_HAS_VIDEO 0
#define PJSUA_MAX_CALLS 4
#define PJSUA_MAX_ACC 4
#define PJMEDIA_HAS_SRTP 1
#define PJ_LOG_MAX_LEVEL 3
/* The Speex AEC preprocessor's denoiser and AGC gate quiet speech between
 * words, so the far end hears the microphone cut in and out. Keep echo
 * cancellation, drop the extra processing. */
#define PJMEDIA_SPEEX_AEC_USE_DENOISE 0
#define PJMEDIA_SPEEX_AEC_USE_AGC 0

#endif

