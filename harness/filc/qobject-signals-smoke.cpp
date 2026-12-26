// QObject signal/slot smoke test for the Fil-C port.
#include <QCoreApplication>
#include <QMetaObject>
#include <QObject>
#include <QString>
#include <QStringList>
#include <cstdio>

class Emitter : public QObject
{
    Q_OBJECT
public:
    void fireValue(int value) { emit valueChanged(value); }
    void fireText(const QString &text) { emit textChanged(text); }

signals:
    void valueChanged(int value);
    void textChanged(const QString &text);
};

static int fail(const char *message)
{
    std::fprintf(stderr, "signals smoke failed: %s\n", message);
    return 1;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    Emitter emitter;
    QObject receiver;
    int valueCalls = 0;
    int lastValue = 0;
    QStringList texts;

    if (!QObject::connect(&emitter, &Emitter::valueChanged, &receiver,
                          [&](int value) {
                              ++valueCalls;
                              lastValue = value;
                          }))
        return fail("first value connection failed");
    if (!QObject::connect(&emitter, &Emitter::valueChanged, &receiver,
                          [&](int value) {
                              if (value == 7)
                                  texts << QStringLiteral("seven");
                          }))
        return fail("second value connection failed");
    if (!QObject::connect(&emitter, &Emitter::textChanged, &receiver,
                          [&](const QString &text) { texts << text; }))
        return fail("text connection failed");

    QMetaObject::Connection disconnected =
            QObject::connect(&emitter, &Emitter::valueChanged, &receiver,
                             [&](int value) { lastValue = -value; });
    if (!disconnected)
        return fail("temporary connection failed");
    QObject::disconnect(disconnected);

    emitter.fireValue(7);
    emitter.fireText(QStringLiteral("hello"));

    if (valueCalls != 1 || lastValue != 7)
        return fail("value signal results are wrong");
    if (texts != QStringList({QStringLiteral("seven"), QStringLiteral("hello")}))
        return fail("text signal results are wrong");

    int destroyed = 0;
    {
        QObject temporary;
        if (!QObject::connect(&temporary, &QObject::destroyed, &receiver,
                              [&]() { ++destroyed; }))
            return fail("destroyed connection failed");
    }
    if (destroyed != 1)
        return fail("destroyed signal did not fire once");

    std::printf("signals smoke passed: valueCalls=%d destroyed=%d\n", valueCalls,
                destroyed);
    return 0;
}

#include "qobject-signals-smoke.moc"
