// QtConcurrent smoke test for the Fil-C port.
// Build and run: harness/filc/smoke.sh concurrent
#include <QDebug>
#include <QList>
#include <QtConcurrent>

int main()
{
    const QList<int> input{1, 2, 3};
    const QList<int> output = QtConcurrent::blockingMapped(input, [](int x) { return x * x; });

    qInfo() << "concurrent" << output;
    if (output != QList<int>({1, 4, 9}))
        return 1;
    return 0;
}
