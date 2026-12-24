// Norns Spectrum - a 16-band analyser of whatever a norns is playing.
//
// The bands arrive on Patternflow's audio lanes as 23-bit packets, the way
// Norns Arc's lights do (see arc/norns_arc/pattern.cpp):
//
//   bits 19-22  counter, so a held note still counts as fresh data
//   bits 17-18  which four bands these are, lowest first
//   bits  1-16  four levels, 0-15, lowest band first
//   bit      0  odd parity over the whole packet
//
// Drawn for a Patternflow with its long edge towards you.
//
// Knobs: K1 colour, K2 how fast bars fall, K3 style, K4 height.
// Press a knob to put it back to its default.
#include "pf_module.h"

namespace NornsSpectrum {

const char* NAME = "Norns Spectrum";
const char* KNOB_LABELS[4] = {"Colour", "Fall", "Style", "Height"};

constexpr int BANDS = 16;
constexpr int HEIGHT = 64;
constexpr int BAR = 8;  // 16 of them fill the panel's 128 pixels
constexpr int LIVE_AT = 12;
constexpr uint32_t LOST_AFTER_MS = 700;

float target[BANDS];
float shown[BANDS];
float peak[BANDS];
float peakSpeed[BANDS];
float peakWait[BANDS];
float lastValue[4];
int trust = 0;
uint32_t lastGoodMs = 0;

float hue = 0.0f;
float fall = 1.0f;
float height = 1.0f;
int style = 0;       // 0 bars, 1 blocks, 2 mirrored
int styleTurn = 0;

float limit(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }

void setup() {
  for (int i = 0; i < BANDS; i++) {
    target[i] = shown[i] = peak[i] = peakSpeed[i] = peakWait[i] = 0.0f;
  }
  for (int i = 0; i < 4; i++) lastValue[i] = 0.0f;
}

inline bool oddParity(uint32_t v) {
  v ^= v >> 16;
  v ^= v >> 8;
  v ^= v >> 4;
  v ^= v >> 2;
  v ^= v >> 1;
  return (v & 1u) != 0;
}

void receive(float value, uint32_t now) {
  if (!(value >= 0.0f && value < 1.0f)) return;
  const uint32_t packet = (uint32_t)(value * 8388608.0f);
  if (!oddParity(packet)) {
    trust = trust > 4 ? trust - 4 : 0;
    return;
  }
  if (trust < LIVE_AT * 2) trust++;
  lastGoodMs = now;
  const int group = (int)((packet >> 17) & 3u);
  for (int i = 0; i < 4; i++) {
    target[group * 4 + i] = (float)((packet >> (13 - i * 4)) & 15u) / 15.0f;
  }
}

void update(float dt, const InputFrame& input) {
  for (int i = 0; i < 4; i++) {
    // Read lanes even while a knob is being turned, when they are parked.
    const float v = input.knobAudioValue[i];
    if (v != lastValue[i]) {
      lastValue[i] = v;
      receive(v, input.now);
    }
  }
  // While a lane is active its delta is the lane moving, not a hand.
  if (!input.knobAudioActive[0]) hue += 0.02f * (float)input.knobDeltas[0];
  if (!input.knobAudioActive[1]) fall = limit(fall + 0.1f * (float)input.knobDeltas[1], 0.2f, 4.0f);
  if (!input.knobAudioActive[2]) styleTurn += input.knobDeltas[2];
  if (!input.knobAudioActive[3]) height = limit(height + 0.05f * (float)input.knobDeltas[3], 0.3f, 2.0f);
  while (styleTurn >= 3) { styleTurn -= 3; style = (style + 1) % 3; }
  while (styleTurn <= -3) { styleTurn += 3; style = (style + 2) % 3; }
  if (input.btnPressed[0]) hue = 0.0f;
  if (input.btnPressed[1]) fall = 1.0f;
  if (input.btnPressed[2]) { style = 0; styleTurn = 0; }
  if (input.btnPressed[3]) height = 1.0f;

  if ((uint32_t)(input.now - lastGoodMs) > LOST_AFTER_MS) trust = 0;
  const bool live = trust >= LIVE_AT;

  float rise = dt * 35.0f;
  if (rise > 1.0f) rise = 1.0f;
  for (int i = 0; i < BANDS; i++) {
    const float goal = live ? limit(target[i] * height, 0.0f, 1.0f) : 0.0f;
    if (goal > shown[i]) {
      shown[i] += (goal - shown[i]) * rise;
    } else {
      shown[i] -= dt * 1.6f * fall;
      if (shown[i] < goal) shown[i] = goal;
    }
    if (shown[i] >= peak[i]) {
      peak[i] = shown[i];
      peakSpeed[i] = 0.0f;
      peakWait[i] = 0.4f;
    } else if (peakWait[i] > 0.0f) {
      peakWait[i] -= dt;
    } else {
      peakSpeed[i] += dt * 1.5f * fall;
      peak[i] -= peakSpeed[i] * dt;
      if (peak[i] < shown[i]) peak[i] = shown[i];
    }
  }
}

void hsv(float h, float s, float v, uint8_t& r, uint8_t& g, uint8_t& b) {
  h = (h - floorf(h)) * 6.0f;
  const int sector = (int)h;
  const float f = h - (float)sector;
  const float p = v * (1.0f - s), q = v * (1.0f - s * f), t = v * (1.0f - s * (1.0f - f));
  float rr = v, gg = t, bb = p;
  if (sector == 1) { rr = q; gg = v; bb = p; }
  else if (sector == 2) { rr = p; gg = v; bb = t; }
  else if (sector == 3) { rr = p; gg = q; bb = v; }
  else if (sector == 4) { rr = t; gg = p; bb = v; }
  else if (sector == 5) { rr = v; gg = p; bb = q; }
  r = (uint8_t)(rr * 255.0f);
  g = (uint8_t)(gg * 255.0f);
  b = (uint8_t)(bb * 255.0f);
}

// one row of a bar; up is 0 at the base and 1 at full height
void row(int band, int y, float up, float level, bool isPeak) {
  uint8_t r, g, b;
  if (isPeak) {
    r = g = b = 210;
  } else {
    // teal at the bottom, through violet, to pink at the top
    hsv(0.48f + 0.42f * up + hue, 0.9f, 0.45f + 0.55f * level, r, g, b);
  }
  for (int x = 0; x < BAR - 1; x++) PFCanvas::setPixel(band * BAR + x, y, r, g, b);
}

void draw() {
  PFCanvas::clear();
  const bool mirrored = style == 2;
  const int room = mirrored ? HEIGHT / 2 : HEIGHT;
  for (int band = 0; band < BANDS; band++) {
    int filled = 1 + (int)(shown[band] * (float)(room - 2) + 0.5f);
    int mark = 1 + (int)(peak[band] * (float)(room - 2) + 0.5f);
    if (style == 1) {  // whole blocks: three lit rows, then a gap
      filled = (filled + 3) / 4 * 4;
      mark = (mark + 3) / 4 * 4 - 2;
    }
    for (int i = 0; i < room; i++) {
      const bool isPeak = i == mark && peak[band] > 0.02f && i >= filled;
      if (!isPeak && i >= filled) continue;
      if (style == 1 && !isPeak && i % 4 == 3) continue;
      const float up = (float)i / (float)(room - 1);
      if (mirrored) {
        row(band, HEIGHT / 2 - 1 - i, up, shown[band], isPeak);
        row(band, HEIGHT / 2 + i, up, shown[band], isPeak);
      } else {
        row(band, HEIGHT - 1 - i, up, shown[band], isPeak);
      }
    }
  }
  PFCanvas::present();
}

}  // namespace NornsSpectrum

PF_REGISTER_PATTERN(NornsSpectrum)
