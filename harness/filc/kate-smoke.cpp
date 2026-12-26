// Small Kate-like text editor sample for the Fil-C Qt port.
// Uses only plain C++ with lambdas (no Q_OBJECT/moc), so it links with fil++
// and the static QtWidgets build.
#include <QAction>
#include <QApplication>
#include <QFile>
#include <QFileDialog>
#include <QMainWindow>
#include <QMenu>
#include <QKeySequence>
#include <QMenuBar>
#include <QSaveFile>
#include <QStatusBar>
#include <QString>
#include <QStringList>
#include <QTemporaryDir>
#include <QTextCursor>
#include <QTextEdit>
#include <QTextStream>
#include <QTimer>
#include <QtPlugin>

#include <cstdio>

Q_IMPORT_PLUGIN(QMinimalIntegrationPlugin)

class KateWindow : public QMainWindow
{
public:
    KateWindow()
    {
        setWindowTitle(QStringLiteral("Kate Sample"));
        resize(640, 480);

        editor = new QTextEdit(this);
        setCentralWidget(editor);
        statusBar()->showMessage(QStringLiteral("Ready"));

        QMenu *fileMenu = menuBar()->addMenu(QStringLiteral("&File"));

        QAction *newAction = fileMenu->addAction(QStringLiteral("&New"));
        newAction->setShortcut(QKeySequence::New);
        connect(newAction, &QAction::triggered, this, [this]() {
            editor->clear();
            currentPath.clear();
            setWindowTitle(QStringLiteral("Kate Sample"));
            statusBar()->showMessage(QStringLiteral("New document"));
        });

        QAction *openAction = fileMenu->addAction(QStringLiteral("&Open..."));
        openAction->setShortcut(QKeySequence::Open);
        connect(openAction, &QAction::triggered, this, [this]() {
            const QString path = QFileDialog::getOpenFileName(
                    this, QStringLiteral("Open File"), QString(),
                    QStringLiteral("Text Files (*.txt);;All Files (*)"));
            if (!path.isEmpty())
                openFile(path);
        });

        QAction *saveAction = fileMenu->addAction(QStringLiteral("&Save"));
        saveAction->setShortcut(QKeySequence::Save);
        connect(saveAction, &QAction::triggered, this, [this]() {
            if (currentPath.isEmpty()) {
                const QString path = QFileDialog::getSaveFileName(
                        this, QStringLiteral("Save File"), QString(),
                        QStringLiteral("Text Files (*.txt);;All Files (*)"));
                if (!path.isEmpty())
                    saveFile(path);
            } else {
                saveFile(currentPath);
            }
        });

        fileMenu->addSeparator();
        QAction *quitAction = fileMenu->addAction(QStringLiteral("&Quit"));
        quitAction->setShortcut(QKeySequence::Quit);
        connect(quitAction, &QAction::triggered, this, [this]() {
            close();
        });
    }

    QTextEdit *textEdit() const { return editor; }

    bool openFile(const QString &path)
    {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
            statusBar()->showMessage(QStringLiteral("Open failed: ") + path);
            return false;
        }
        QTextStream in(&file);
        editor->setPlainText(in.readAll());
        currentPath = path;
        setWindowTitle(QStringLiteral("Kate Sample - ") + path);
        statusBar()->showMessage(QStringLiteral("Opened ") + path);
        return true;
    }

    bool saveFile(const QString &path)
    {
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
            statusBar()->showMessage(QStringLiteral("Save failed: ") + path);
            return false;
        }
        QTextStream out(&file);
        out << editor->toPlainText();
        out.flush();
        if (out.status() != QTextStream::Ok) {
            file.cancelWriting();
            statusBar()->showMessage(QStringLiteral("Save failed: ") + path);
            return false;
        }
        if (!file.commit()) {
            statusBar()->showMessage(QStringLiteral("Save failed: ") + path);
            return false;
        }
        currentPath = path;
        setWindowTitle(QStringLiteral("Kate Sample - ") + path);
        statusBar()->showMessage(QStringLiteral("Saved ") + path);
        return true;
    }

private:
    QTextEdit *editor = nullptr;
    QString currentPath;
};

static int runSelfTest(KateWindow &window)
{
    QTextEdit *editor = window.textEdit();

    // 1. Insert text.
    editor->setPlainText(QStringLiteral("first line\n"));
    editor->moveCursor(QTextCursor::End);
    editor->insertPlainText(QStringLiteral("second line\n"));

    // 2. Edit it: append a third line, then replace a word.
    editor->moveCursor(QTextCursor::End);
    editor->insertPlainText(QStringLiteral("third line\n"));
    editor->moveCursor(QTextCursor::Start);
    editor->moveCursor(QTextCursor::EndOfWord, QTextCursor::KeepAnchor);
    editor->insertPlainText(QStringLiteral("FIRST"));
    const QString expected = QStringLiteral("FIRST line\nsecond line\nthird line\n");
    if (editor->toPlainText() != expected) {
        std::fprintf(stderr, "FAIL: edited text mismatch: '%s'\n",
                     editor->toPlainText().toLatin1().constData());
        return 1;
    }

    // 3. Save to a temporary file.
    QTemporaryDir dir;
    if (!dir.isValid()) {
        std::fprintf(stderr, "FAIL: cannot create temporary directory\n");
        return 1;
    }
    const QString path = dir.filePath(QStringLiteral("kate-sample.txt"));
    if (!window.saveFile(path)) {
        std::fprintf(stderr, "FAIL: saveFile failed for %s\n",
                     path.toLatin1().constData());
        return 1;
    }

    // 4. Load it back and verify the content.
    editor->clear();
    if (!editor->toPlainText().isEmpty()) {
        std::fprintf(stderr, "FAIL: editor did not clear\n");
        return 1;
    }
    if (!window.openFile(path)) {
        std::fprintf(stderr, "FAIL: openFile failed for %s\n",
                     path.toLatin1().constData());
        return 1;
    }
    const QString reloaded = editor->toPlainText();
    if (reloaded != expected) {
        std::fprintf(stderr, "FAIL: reloaded text mismatch: '%s'\n",
                     reloaded.toLatin1().constData());
        return 1;
    }

    std::printf("kate smoke passed: %d lines, %d chars, file=%s\n",
                3, int(reloaded.size()), path.toLatin1().constData());
    return 0;
}

int main(int argc, char **argv)
{
    QApplication app(argc, argv);

    KateWindow window;
    window.show();

    const QStringList args = QCoreApplication::arguments();
    const bool smoke = qEnvironmentVariableIsSet("KATE_SMOKE")
            || args.contains(QStringLiteral("--smoke"));
    QString fileToOpen;
    for (int i = 1; i < args.size(); ++i) {
        if (args.at(i) == QStringLiteral("--smoke"))
            continue;
        if (!args.at(i).startsWith(QLatin1Char('-'))) {
            fileToOpen = args.at(i);
            break;
        }
    }
    if (!fileToOpen.isEmpty())
        window.openFile(fileToOpen);

    if (smoke) {
        int rc = 0;
        QTimer::singleShot(0, &window, [&]() {
            rc = runSelfTest(window);
            app.quit();
        });
        const int appRc = app.exec();
        window.close();
        return rc != 0 ? rc : appRc;
    }

    return app.exec();
}
