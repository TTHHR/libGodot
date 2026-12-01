
#define GLFW_INCLUDE_NONE

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

#include <GLFW/glfw3.h>
#define GLFW_EXPOSE_NATIVE_COCOA
#include <GLFW/glfw3native.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#define GLAD_GLES2
#include <glad/gl.h>

#include <cstdio>
#include <cstdlib>

#define GLAD_GLES2
#include <glad/gl.h>

static void* getGLProc(const char* name) {
    return reinterpret_cast<void*>(
        eglGetProcAddress(name)
    );
}

static void glfwErrorCallback(int code, const char* description) {
    fprintf(stderr, "GLFW Error %d: %s\n", code, description);
}

static void printEGLError(const char* msg) {
    fprintf(stderr, "%s: EGL error = 0x%x\n",
            msg, eglGetError());
}

int main() {
    @autoreleasepool {

        glfwSetErrorCallback(glfwErrorCallback);

        if (!glfwInit()) {
            return -1;
        }

        // GLFW 只负责创建 Cocoa 窗口，不创建 OpenGL Context
        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        glfwWindowHint(GLFW_RESIZABLE, GLFW_TRUE);

        GLFWwindow* window = glfwCreateWindow(
            1280, 720,
            "GLFW + ANGLE OpenGL ES",
            nullptr, nullptr
        );

        if (!window) {
            glfwTerminate();
            return -1;
        }

        // 获取 Cocoa 原生窗口
        NSWindow* nsWindow =
            glfwGetCocoaWindow(window);

        NSView* nsView = [nsWindow contentView];

        // ANGLE macOS EGL 需要 CALayer
        [nsView setWantsLayer:YES];

        CALayer* layer = [nsView layer];

        [layer setContentsScale:
            [nsWindow backingScaleFactor]];

        // 初始化 EGL
        EGLDisplay display = eglGetDisplay(
            EGL_DEFAULT_DISPLAY
        );

        if (display == EGL_NO_DISPLAY) {
            printEGLError("eglGetDisplay");
            return -1;
        }

        EGLint major, minor;

        if (!eglInitialize(display, &major, &minor)) {
            printEGLError("eglInitialize");
            return -1;
        }

        printf("EGL Version: %d.%d\n", major, minor);

        #define CHECK_FUNC(fn) \
    do { \
        fprintf(stderr, #fn " = %p\n", \
            reinterpret_cast<void*>(fn)); \
        fflush(stderr); \
        if (!(fn)) { \
            fprintf(stderr, #fn " is NULL!\n"); \
            abort(); \
        } \
    } while (0)

CHECK_FUNC(eglChooseConfig);
CHECK_FUNC(eglCreateWindowSurface);
CHECK_FUNC(eglCreateContext);
CHECK_FUNC(eglMakeCurrent);
CHECK_FUNC(eglSwapBuffers);
CHECK_FUNC(eglGetProcAddress);


        // 选择 GLES3 Config
        const EGLint configAttributes[] = {
            EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
            EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
            EGL_RED_SIZE, 8,
            EGL_GREEN_SIZE, 8,
            EGL_BLUE_SIZE, 8,
            EGL_ALPHA_SIZE, 8,
            EGL_NONE
        };

        EGLConfig config;
        EGLint numConfigs = 0;

        if (!eglChooseConfig(
                display,
                configAttributes,
                &config,
                1,
                &numConfigs) || numConfigs == 0) {
            printEGLError("eglChooseConfig");
            return -1;
        }

        // 创建 EGL Surface
        EGLSurface surface = eglCreateWindowSurface(
            display,
            config,
            (EGLNativeWindowType)layer,
            nullptr
        );

        if (surface == EGL_NO_SURFACE) {
            printEGLError("eglCreateWindowSurface");
            return -1;
        }

        // 创建 GLES 3 Context
        const EGLint contextAttributes[] = {
            EGL_CONTEXT_CLIENT_VERSION, 3,
            EGL_NONE
        };

        EGLContext context = eglCreateContext(
            display,
            config,
            EGL_NO_CONTEXT,
            contextAttributes
        );

        if (context == EGL_NO_CONTEXT) {
            printEGLError("eglCreateContext");
            return -1;
        }

        if (!eglMakeCurrent(
                display,
                surface,
                surface,
                context)) {
            printEGLError("eglMakeCurrent");
            return -1;
        }

int version = gladLoadGLES2(
    (GLADloadfunc)eglGetProcAddress
);

if (!version) {
    fprintf(stderr, "GLAD initialization failed!\n");
    return -1;
}

printf("GLAD initialized: %d\n", version);

        // 渲染循环
        while (!glfwWindowShouldClose(window)) {

            glfwPollEvents();

            int width, height;
            glfwGetFramebufferSize(window, &width, &height);

            glViewport(0, 0, width, height);

            glClearColor(0.1f, 0.2f, 0.4f, 1.0f);
            glClear(GL_COLOR_BUFFER_BIT);

            eglSwapBuffers(display, surface);
        }

        // 清理 EGL
        eglMakeCurrent(
            display,
            EGL_NO_SURFACE,
            EGL_NO_SURFACE,
            EGL_NO_CONTEXT
        );

        eglDestroyContext(display, context);
        eglDestroySurface(display, surface);
        eglTerminate(display);

        glfwDestroyWindow(window);
        glfwTerminate();
    }

    return 0;
}
