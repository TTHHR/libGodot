#include "displayserver_embedded.h"

#ifdef APPLE_EMBEDDED_ENABLED

#import "drivers/apple_embedded/tts_apple_embedded.h"

void DisplayServerEmbedded::initialize_tts() const {
	const_cast<DisplayServerEmbedded *>(this)->tts = (__bridge_retained void *)[[GDTTTS alloc] init];
}

void DisplayServerEmbedded::release_tts() {
	if (!tts) {
		return;
	}
	GDTTTS *tts_impl = (__bridge_transfer GDTTTS *)tts;
	(void)tts_impl;
	tts = nullptr;
}

bool DisplayServerEmbedded::tts_is_speaking() const {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL_V(tts_impl, false);
	return [tts_impl isSpeaking];
}

bool DisplayServerEmbedded::tts_is_paused() const {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL_V(tts_impl, false);
	return [tts_impl isPaused];
}

TypedArray<Dictionary> DisplayServerEmbedded::tts_get_voices() const {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL_V(tts_impl, TypedArray<Dictionary>());
	return [tts_impl getVoices];
}

void DisplayServerEmbedded::tts_speak(const String &p_text, const String &p_voice, int p_volume, float p_pitch, float p_rate, int64_t p_utterance_id, bool p_interrupt) {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL(tts_impl);
	[tts_impl speak:p_text voice:p_voice volume:p_volume pitch:p_pitch rate:p_rate utterance_id:p_utterance_id interrupt:p_interrupt];
}

void DisplayServerEmbedded::tts_pause() {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL(tts_impl);
	[tts_impl pauseSpeaking];
}

void DisplayServerEmbedded::tts_resume() {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL(tts_impl);
	[tts_impl resumeSpeaking];
}

void DisplayServerEmbedded::tts_stop() {
	if (unlikely(!tts)) {
		initialize_tts();
	}
	GDTTTS *tts_impl = (__bridge GDTTTS *)tts;
	ERR_FAIL_NULL(tts_impl);
	[tts_impl stopSpeaking];
}

#endif
