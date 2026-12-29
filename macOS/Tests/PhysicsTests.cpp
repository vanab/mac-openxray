#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

#include <ode/ode.h>
#include "lcp.h"
#include "quickstep.h"

// Simulate a failed direct solve at the same boundary as a real LCP error.
// The normal and iterative integrators below are the engine implementations.
static bool inject;
static int attempts, retries;
static bool solve(int n, dReal* a, dReal* x, dReal* b, dReal* w,
    int nub, dReal* lo, dReal* hi, int* findex)
{
    ++attempts;
    assert(dSolveLCP(n, a, x, b, w, nub, lo, hi, findex));
    if (!inject)
        return true;
    std::fill_n(x, n, 1e10f);
    return false;
}
static void retry(dxWorld* world, dxBody* const* body, int nb, dxJoint** joint, int nj, dReal dt)
{
    ++retries;
    dxQuickStepper(world, body, nb, joint, nj, dt);
}
#define dSolveLCP solve
#define dxQuickStepper retry
#include "step.cpp"
#undef dxQuickStepper
#undef dSolveLCP

static int warnings;
static void report(int, const char*, va_list) { ++warnings; }

static void testStatus()
{
    dSetMessageHandler(report);
    auto scalar = [](float coefficient, int nub, bool expected)
    {
        dReal a[4]{coefficient}, x{}, b = 2, w{}, lo = 0, hi = dInfinity;
        const bool success = dSolveLCP(1, a, &x, &b, &w, nub, &lo, &hi, nullptr);
        assert(success == expected);
        if (success)
            assert(std::abs(x - 1) < 1e-6f);
    };
    scalar(2, 1, true);
    scalar(2, 0, true);
    assert(warnings == 0);
    scalar(-1, 0, false);
    assert(warnings == 1);
    dSetMessageHandler(nullptr);
}

enum class Scenario { Exact, Fallback, Iterative };
static std::vector<float> step(Scenario mode, bool constrained)
{
    dRandSetSeed(137);
    auto world = dWorldCreate();
    dWorldSetGravity(world, 0, -19.62f, 0);
    dBodyID bodies[] = {dBodyCreate(world), dBodyCreate(world)};
    dMass mass;
    dMassSetBoxTotal(&mass, 2, .3f, .7f, .4f);
    for (int i = 0; i != 2; ++i)
    {
        dBodySetMass(bodies[i], &mass);
        dBodySetPosition(bodies[i], float(i), 1, 0);
        dBodySetAngularVel(bodies[i], 2.f, -3.f, float(i + 1));
        dBodyAddForce(bodies[i], 8, 2, 3);
        dBodyAddTorque(bodies[i], .05f, -.03f, .04f);
    }
    dJointFeedback feedback{};
    if (constrained)
    {
        auto ball = dJointCreateBall(world, nullptr);
        dJointAttach(ball, bodies[0], bodies[1]);
        dJointSetBallAnchor(ball, .5f, 1, 0);
        dJointSetFeedback(ball, &feedback);
    }
    attempts = retries = 0;
    inject = mode == Scenario::Fallback;
    if (mode == Scenario::Iterative)
        dWorldQuickStep(world, .01f);
    else
        dWorldStep(world, .01f);
    assert(attempts == (constrained && mode != Scenario::Iterative));
    assert(retries == (constrained && inject));
    std::vector<float> values;
    auto append = [&](const dReal* p, int n = 3) { values.insert(values.end(), p, p + n); };
    for (auto body : bodies)
    {
        append(dBodyGetPosition(body));
        append(dBodyGetQuaternion(body), 4);
        append(dBodyGetLinearVel(body));
        append(dBodyGetAngularVel(body));
        for (int j = 0; j < 3; ++j)
        {
            assert(dBodyGetForce(body)[j] == 0);
            assert(dBodyGetTorque(body)[j] == 0);
        }
    }
    append(feedback.f1);
    append(feedback.f2);
    append(feedback.t1);
    append(feedback.t2);
    dWorldDestroy(world);
    for (float value : values)
        assert(std::isfinite(value) && std::abs(value) < 1e5f);
    return values;
}

int main()
{
    testStatus();
    step(Scenario::Exact, true);
    assert(step(Scenario::Exact, false) == step(Scenario::Fallback, false));
    const auto control = step(Scenario::Iterative, true);
    const auto recovered = step(Scenario::Fallback, true);
    assert(control.size() == recovered.size());
    for (size_t i = 0; i < control.size(); ++i)
        assert(std::abs(control[i] - recovered[i]) < 1e-5f);
    std::puts("Physics solve status, force, torque and joint feedback passed");
}
