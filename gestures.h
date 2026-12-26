#pragma once
#include <vector>

struct GesturePoint {
    double x, y;
};

enum class Gesture { Unknown, Line, Circle, Check, Triangle, Square, Star, Heart, Z };
inline constexpr Gesture shapes[] = {
    Gesture::Line, Gesture::Circle, Gesture::Check, Gesture::Triangle,
    Gesture::Square, Gesture::Star, Gesture::Heart, Gesture::Z
};

using Stroke = std::vector<GesturePoint>;
Stroke gestureOutline(Gesture gesture);
Gesture recognize(const Stroke& points);
