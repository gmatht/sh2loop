// QSaveFile smoke test for the Fil-C port.
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QSaveFile>
#include <QTemporaryDir>
#include <cstdio>

static int fail(const char *message)
{
    std::fprintf(stderr, "qsavefile smoke failed: %s\n", message);
    return 1;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    QTemporaryDir dir;
    if (!dir.isValid())
        return fail("temporary directory failed");

    const QString path = dir.filePath(QStringLiteral("save.txt"));
    const QByteArray firstData("hello savefile\n");

    QSaveFile first(path);
    first.setDirectWriteFallback(false);
    if (!first.open(QIODevice::WriteOnly))
        return fail("first open failed");
    if (first.write(firstData) != firstData.size())
        return fail("first write failed");
    if (QFile::exists(path))
        return fail("target exists before commit");
    if (!first.commit())
        return fail("first commit failed");

    QFile check(path);
    if (!check.open(QIODevice::ReadOnly))
        return fail("reading committed file failed");
    if (check.readAll() != firstData)
        return fail("committed content is wrong");
    check.close();

    const QByteArray secondData("replaced\n");
    QSaveFile second(path);
    if (!second.open(QIODevice::WriteOnly))
        return fail("overwrite open failed");
    if (second.write(secondData) != secondData.size())
        return fail("overwrite write failed");
    if (!second.commit())
        return fail("overwrite commit failed");

    if (!check.open(QIODevice::ReadOnly))
        return fail("reading overwritten file failed");
    if (check.readAll() != secondData)
        return fail("overwritten content is wrong");
    check.close();

    const QString canceledPath = dir.filePath(QStringLiteral("canceled.txt"));
    QSaveFile canceled(canceledPath);
    if (!canceled.open(QIODevice::WriteOnly))
        return fail("cancel open failed");
    if (canceled.write("discard") != 7)
        return fail("cancel write failed");
    canceled.cancelWriting();
    if (QFile::exists(canceledPath))
        return fail("canceled file exists");

    const QStringList files = QDir(dir.path()).entryList(QDir::Files);
    if (files != QStringList{QStringLiteral("save.txt")})
        return fail("unexpected temporary files remain");

    std::printf("qsavefile smoke passed: size=%lld\n",
                static_cast<long long>(secondData.size()));
    return 0;
}
