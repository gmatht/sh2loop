// QProcess smoke test for the Fil-C port.
#include <QCoreApplication>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <cstdio>

static int fail(const char *message)
{
    std::fprintf(stderr, "qprocess smoke failed: %s\n", message);
    return 1;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    QProcess echo;
    echo.start(QStringLiteral("/bin/echo"),
               QStringList{QStringLiteral("hello"), QStringLiteral("fil-c")});
    if (!echo.waitForStarted(5000))
        return fail("echo did not start");
    if (!echo.waitForFinished(5000))
        return fail("echo did not finish");
    if (echo.exitStatus() != QProcess::NormalExit || echo.exitCode() != 0)
        return fail("echo did not exit normally with 0");
    if (echo.readAllStandardOutput() != QByteArray("hello fil-c\n"))
        return fail("unexpected echo output");
    if (!echo.readAllStandardError().isEmpty())
        return fail("unexpected echo stderr");

    QProcess shell;
    shell.start(QStringLiteral("/bin/sh"),
                QStringList{QStringLiteral("-c"),
                            QStringLiteral("printf foo; printf bar >&2; exit 7")});
    if (!shell.waitForStarted(5000))
        return fail("shell did not start");
    if (!shell.waitForFinished(5000))
        return fail("shell did not finish");
    if (shell.exitStatus() != QProcess::NormalExit || shell.exitCode() != 7)
        return fail("unexpected shell exit status");
    if (shell.readAllStandardOutput() != QByteArray("foo"))
        return fail("unexpected shell stdout");
    if (shell.readAllStandardError() != QByteArray("bar"))
        return fail("unexpected shell stderr");

    std::printf("qprocess smoke passed: echo=0 shell=7\n");
    return 0;
}
