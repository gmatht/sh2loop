// QtGui smoke test for Fil-C, using the minimal static QPA plugin.
#include <QBackingStore>
#include <QColor>
#include <QGuiApplication>
#include <QImage>
#include <QPainter>
#include <QPixmap>
#include <QRegion>
#include <QScreen>
#include <QWindow>
#include <QtPlugin>

#include <cstdio>
#include <cstring>

Q_IMPORT_PLUGIN(QMinimalIntegrationPlugin)

static bool expect(bool condition, const char *what)
{
    if (!condition)
        std::fprintf(stderr, "FAIL: %s\n", what);
    return condition;
}

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    bool ok = true;

    const QByteArray platform = QGuiApplication::platformName().toLatin1();
    ok &= expect(std::strcmp(platform.constData(), "minimal") == 0,
                 "QPA platform is not minimal");

    QScreen *screen = QGuiApplication::primaryScreen();
    ok &= expect(screen != nullptr, "no primary screen");
    if (screen) {
        const QRect geometry = screen->geometry();
        ok &= expect(geometry.width() > 0 && geometry.height() > 0,
                     "primary screen has no size");
        std::printf("platform=%s screen=%dx%d depth=%d\n",
                    platform.constData(), geometry.width(), geometry.height(),
                    screen->depth());
    }

    QImage image(64, 64, QImage::Format_ARGB32);
    image.fill(Qt::transparent);
    {
        QPainter painter(&image);
        ok &= expect(painter.isActive(), "QPainter is not active on QImage");
        painter.fillRect(QRect(0, 0, 32, 32), QColor(255, 0, 0));
        painter.fillRect(QRect(32, 0, 32, 32), QColor(0, 255, 0));
        painter.fillRect(QRect(0, 32, 32, 32), QColor(0, 0, 255));
        painter.fillRect(QRect(32, 32, 32, 32), QColor(255, 255, 0));
        painter.setCompositionMode(QPainter::CompositionMode_SourceOver);
        painter.fillRect(QRect(8, 8, 4, 4), QColor(0, 0, 0, 128));
    }
    ok &= expect(image.pixelColor(0, 0) == QColor(255, 0, 0), "QImage red quadrant");
    ok &= expect(image.pixelColor(40, 0) == QColor(0, 255, 0), "QImage green quadrant");
    ok &= expect(image.pixelColor(0, 40) == QColor(0, 0, 255), "QImage blue quadrant");
    ok &= expect(image.pixelColor(40, 40) == QColor(255, 255, 0), "QImage yellow quadrant");

    QPixmap pixmap = QPixmap::fromImage(image);
    ok &= expect(!pixmap.isNull(), "QPixmap is null");
    if (!pixmap.isNull())
        ok &= expect(pixmap.toImage().pixelColor(0, 0) == QColor(255, 0, 0),
                     "QPixmap round-trip pixel");

    QWindow window;
    window.setSurfaceType(QWindow::RasterSurface);
    window.setGeometry(0, 0, 100, 80);
    window.show();
    QCoreApplication::processEvents();
    ok &= expect(window.isVisible(), "QWindow is not visible");

    QBackingStore store(&window);
    store.resize(QSize(100, 80));
    store.beginPaint(QRegion(0, 0, 100, 80));
    QPaintDevice *device = store.paintDevice();
    ok &= expect(device != nullptr, "backing store has no paint device");
    if (device) {
        ok &= expect(device->width() == 100 && device->height() == 80,
                     "backing store size mismatch");
        QPainter painter(device);
        ok &= expect(painter.isActive(), "QPainter is not active on backing store");
        painter.fillRect(QRect(0, 0, 100, 80), QColor(1, 2, 3));
        painter.fillRect(QRect(10, 20, 30, 40), QColor(200, 100, 50));
    }
    store.endPaint();
    store.flush(QRegion(0, 0, 100, 80), &window);

    window.hide();
    QCoreApplication::processEvents();

    if (!ok)
        return 1;
    std::printf("qtgui smoke passed\n");
    return 0;
}
