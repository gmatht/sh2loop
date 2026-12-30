// QReadWriteLock smoke test for the Fil-C port.
#include <QCoreApplication>
#include <QReadLocker>
#include <QReadWriteLock>
#include <QThread>
#include <QWriteLocker>
#include <cstdio>

static int fail(const char *message)
{
    std::fprintf(stderr, "qreadwritelock smoke failed: %s\n", message);
    return 1;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    QReadWriteLock basic;
    if (!basic.tryLockForRead(100))
        return fail("basic read lock failed");
    basic.unlock();
    if (!basic.tryLockForWrite(100))
        return fail("basic write lock failed");
    basic.unlock();

    QReadWriteLock recursive(QReadWriteLock::Recursive);
    recursive.lockForRead();
    recursive.lockForRead();
    recursive.unlock();
    recursive.unlock();
    recursive.lockForWrite();
    recursive.lockForWrite();
    recursive.unlock();
    recursive.unlock();

    QReadWriteLock shared;
    int counter = 0;
    int readerChecks = 0;
    int badReader = 0;

    QThread *writer = QThread::create([&]() {
        for (int i = 0; i < 5000; ++i) {
            QWriteLocker locker(&shared);
            ++counter;
        }
    });
    QThread *reader = QThread::create([&]() {
        for (int i = 0; i < 5000; ++i) {
            QReadLocker locker(&shared);
            if (counter < 0 || counter > 5000)
                badReader = 1;
            ++readerChecks;
        }
    });
    if (!writer || !reader)
        return fail("thread creation failed");

    writer->start();
    reader->start();
    const bool writerDone = writer->wait(10000);
    const bool readerDone = reader->wait(10000);
    delete writer;
    delete reader;

    if (!writerDone || !readerDone)
        return fail("worker thread timed out");
    if (badReader || counter != 5000 || readerChecks != 5000)
        return fail("shared counter or reader check is wrong");

    std::printf("qreadwritelock smoke passed: counter=%d readerChecks=%d\n",
                counter, readerChecks);
    return 0;
}
