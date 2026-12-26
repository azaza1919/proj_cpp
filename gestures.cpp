#include "gestures.h"
#include <algorithm>
#include <cmath>

static double distance(GesturePoint a, GesturePoint b) {
    return std::hypot(a.x - b.x, a.y - b.y);
}

// Образцы служат и подсказками на экране, и эталонами для сравнения.
Stroke gestureOutline(Gesture gesture) {
    switch (gesture) {
        case Gesture::Line: return {{0, 1}, {1, 0}};
        case Gesture::Check: return {{0, .54}, {.34, .94}, {1, .06}};
        case Gesture::Triangle: return {{.5, 0}, {1, 1}, {0, 1}, {.5, 0}};
        case Gesture::Square: return {{0, 0}, {1, 0}, {1, 1}, {0, 1}, {0, 0}};
        case Gesture::Star: return {{.5, 0}, {.8, 1}, {0, .37}, {1, .37}, {.2, 1}, {.5, 0}};
        case Gesture::Z: return {{0, 0}, {1, 0}, {0, 1}, {1, 1}};
        case Gesture::Circle:
        case Gesture::Heart: {
            Stroke curve;
            for (int i = 0; i <= 80; ++i) {
                double t = 2 * std::acos(-1.0) * i / 80;
                if (gesture == Gesture::Circle) {
                    curve.push_back({.5 + .5 * std::cos(t), .5 + .5 * std::sin(t)});
                } else {
                    double y = 13 * std::cos(t) - 5 * std::cos(2*t)
                             - 2 * std::cos(3*t) - std::cos(4*t);
                    curve.push_back({.5 + .5 * std::pow(std::sin(t), 3), (12 - y) / 29});
                }
            }
            return curve;
        }
        default: return {};
    }
}

constexpr int samples = 64;

// Равный шаг по длине пути убирает влияние скорости мыши.
static Stroke sample(const Stroke& path, double length, bool closed) {
    Stroke points;
    size_t i = 1;
    double passed = 0;
    for (int k = 0; k < samples; ++k) {
        double target = length * k / (closed ? samples : samples - 1);
        double segment = distance(path[i-1], path[i]);
        while (i + 1 < path.size() && passed + segment < target) {
            passed += segment;
            ++i;
            segment = distance(path[i-1], path[i]);
        }
        double t = segment > 0 ? (target - passed) / segment : 0;
        auto a = path[i-1], b = path[i];
        points.push_back({a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)});
    }
    return points;
}

static double pathLength(const Stroke& path) {
    double length = 0;
    for (size_t i = 1; i < path.size(); ++i)
        length += distance(path[i-1], path[i]);
    return length;
}

// Вдоль одной оси рука движется вперёд, вдоль другой меняет направление.
// У буквы Z меняется направление по X, у горизонтальных зубцов — по Y.
static bool zigzag(const Stroke& path, bool turnsAlongX) {
    auto across = [turnsAlongX](GesturePoint p) { return turnsAlongX ? p.x : p.y; };
    auto forward = [turnsAlongX](GesturePoint p) { return turnsAlongX ? p.y : p.x; };
    if (std::abs(forward(path.back()) - forward(path.front())) < .72) return false;

    double travel = 0;
    double extreme = across(path.front());
    int direction = extreme < .5 ? 1 : -1;
    int legs = 0;
    for (size_t i = 1; i < path.size(); ++i) {
        travel += std::abs(forward(path[i]) - forward(path[i-1]));
        double value = across(path[i]);
        if (direction * (value - extreme) > 0) extreme = value;
        if (direction * (extreme - value) > .23) {
            if ((direction > 0 && extreme < .62) || (direction < 0 && extreme > .38))
                return false;
            ++legs;
            direction = -direction;
            extreme = value;
        }
    }
    bool complete = direction > 0 ? extreme > .62 : extreme < .38;
    return travel < 1.65 && legs >= 2 && complete;
}

Gesture recognize(const Stroke& raw) {
    if (raw.size() < 2) return Gesture::Unknown;
    // Мелкое дрожание мыши увеличивает длину пути при частых измерениях.
    Stroke points{raw.front()};
    for (size_t i = 1; i + 1 < raw.size(); ++i) {
        if (distance(points.back(), raw[i]) >= 3) points.push_back(raw[i]);
    }
    points.push_back(raw.back());
    double left = points[0].x, right = left, top = points[0].y, bottom = top;
    for (auto p : points) {
        left = std::min(left, p.x);
        right = std::max(right, p.x);
        top = std::min(top, p.y);
        bottom = std::max(bottom, p.y);
    }
    double width = right - left, height = bottom - top;
    double size = std::max(width, height);
    if (size < 24) return Gesture::Unknown;
    double gap = distance(points.front(), points.back());
    double length = pathLength(points);
    if (std::min(width, height) < 10)
        return gap > length * .94 ? Gesture::Line : Gesture::Unknown;

    bool closed = gap < size * .32;
    Stroke path;
    for (auto p : points) path.push_back({(p.x - left) / width, (p.y - top) / height});
    if (!closed && (zigzag(path, true) || zigzag(path, false))) return Gesture::Z;
    if (gap > length * .94) return Gesture::Line;
    if (std::min(width, height) < size * .48) return Gesture::Unknown;
    if (closed) path.push_back(path.front());
    length = pathLength(path);
    auto input = sample(path, length, closed);
    Gesture best = Gesture::Unknown;
    double bestError = .145;
    for (Gesture shape : shapes) {
        if (shape == Gesture::Line) continue;
        auto pattern = gestureOutline(shape);
        bool loop = distance(pattern.front(), pattern.back()) < .01;
        if (closed != loop) continue;
        double expected = pathLength(pattern);
        if (length < expected * .73 || length > expected * 1.4) continue;
        auto reference = sample(pattern, expected, closed);

        // Замкнутую фигуру можно начать с любой точки и обвести в обе стороны.
        for (int direction : {1, -1}) {
            int start = direction == 1 ? 0 : samples - 1;
            for (int shift = 0; shift < (closed ? samples : 1); ++shift) {
                double error = 0;
                for (int i = 0; i < samples; ++i) {
                    int j = (start + shift + direction * i + samples) % samples;
                    error += distance(input[i], reference[j]);
                }
                error /= samples;
                if (error < bestError) {
                    bestError = error;
                    best = shape;
                }
            }
        }
    }
    return best;
}
