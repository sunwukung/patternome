// Norns Arc - four 64-light rings, drawn by a norns like a monome arc.
//
// The lights arrive on Patternflow's four audio lanes. A lane carries a
// float; this pattern reads each new value as a 23-bit packet instead:
//
//   bits 17-22  which group of four lights (0-63, 16 groups per ring)
//   bits  1-16  four brightness levels, 0-15, first light highest
//   bit      0  odd parity over the whole packet
//
//   value = (packet + 0.5) / 2^23
//
// Lane values are read whether or not the lane is "active", because the
// firmware parks a lane for five seconds after its knob is turned and an
// arc has to keep drawing while it is being played.
//
// Rings are numbered in reading order, held upright: top left, top right,
// bottom left, bottom right. Light 0 is at the top, running clockwise.
#include "pf_module.h"

namespace NornsArc {

const char* NAME = "Norns Arc";
const char* KNOB_LABELS[4] = {"Ring 2", "Ring 1", "Ring 4", "Ring 3"};

constexpr int CELL = 32;
constexpr int LIGHTS = 64;
constexpr int LIVE_AT = 12;             // good packets before trusting them
constexpr uint32_t LOST_AFTER_MS = 1500;
constexpr uint8_t NONE = 255;
constexpr uint8_t CENTRE = 254;

const int RING_OF_KNOB[4] = {1, 0, 3, 2};  // K1 is the top RIGHT knob
const int RING_X[4] = {0, 32, 0, 32};
const int RING_Y[4] = {8, 8, 88, 88};

uint8_t lightAt[CELL * CELL];           // which light a pixel belongs to
uint8_t target[4][LIGHTS];
float shown[4][LIGHTS];
float lastValue[4];
int trust = 0;
uint32_t lastGoodMs = 0;
int dial[4] = {0, 0, 0, 0};             // where the knobs are, without norns
bool held[4];

void setup() {
  for (int y = 0; y < CELL; y++) {
    for (int x = 0; x < CELL; x++) {
      const float dx = (float)x - 15.5f;
      const float dy = (float)y - 15.5f;
      const float r = sqrtf(dx * dx + dy * dy);
      uint8_t v = NONE;
      if (r >= 10.4f && r <= 15.9f) {
        float turn = atan2f(dx, -dy) / TWO_PI;  // 0 at the top, clockwise
        if (turn < 0.0f) turn += 1.0f;
        v = (uint8_t)((int)(turn * (float)LIGHTS + 0.5f) % LIGHTS);
      } else if (r < 4.0f) {
        v = CENTRE;
      }
      lightAt[y * CELL + x] = v;
    }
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
  const int group = (int)(packet >> 17);
  for (int i = 0; i < 4; i++) {
    target[group >> 4][(group & 15) * 4 + i] =
        (uint8_t)((packet >> (13 - i * 4)) & 15u);
  }
}

void update(float dt, const InputFrame& input) {
  for (int i = 0; i < 4; i++) {
    const float v = input.knobAudioValue[i];
    if (v != lastValue[i]) {
      lastValue[i] = v;
      receive(v, input.now);
    }
    if (!input.knobAudioActive[i]) {
      dial[RING_OF_KNOB[i]] += input.knobDeltas[i];
    }
    held[RING_OF_KNOB[i]] = input.btnHeld[i];
  }
  if ((uint32_t)(input.now - lastGoodMs) > LOST_AFTER_MS) trust = 0;

  const bool live = trust >= LIVE_AT;
  float step = dt * 22.0f;
  if (step > 1.0f) step = 1.0f;
  for (int ring = 0; ring < 4; ring++) {
    // On its own, each ring is a dot that follows its knob: 24 clicks a turn.
    int dot = (dial[ring] * 8 / 3) % LIGHTS;
    if (dot < 0) dot += LIGHTS;
    for (int i = 0; i < LIGHTS; i++) {
      const float goal = live ? (float)target[ring][i] : (i == dot ? 15.0f : 0.0f);
      shown[ring][i] += (goal - shown[ring][i]) * step;
    }
  }
}

void draw() {
  PFCanvas::clear();
  PFCanvas::setFrame(64, 128);
  for (int ring = 0; ring < 4; ring++) {
    for (int y = 0; y < CELL; y++) {
      for (int x = 0; x < CELL; x++) {
        const uint8_t light = lightAt[y * CELL + x];
        if (light == NONE) continue;
        float level;
        if (light == CENTRE) {
          if (!held[ring]) continue;
          level = 0.5f;
        } else {
          level = 0.05f + 0.95f * shown[ring][light] / 15.0f;
        }
        PFCanvas::setPixel(RING_X[ring] + x, RING_Y[ring] + y,
                           (uint8_t)(255.0f * level),
                           (uint8_t)(196.0f * level),
                           (uint8_t)(128.0f * level));
      }
    }
  }
  PFCanvas::present();
}

}  // namespace NornsArc

PF_REGISTER_PATTERN(NornsArc)
