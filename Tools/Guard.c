// Own the SSH child even if the GUI crashes. No privilege changes or shell.
#include <sys/wait.h>
#include <sys/stat.h>
#include <signal.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>
#include <fcntl.h>
#include <string.h>
#include <time.h>
static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping = 1; }
int main(int argc, char **argv) {
    if (argc < 2) return 125;
    pid_t parent = getppid();
    if (parent == 1) return 125;
    signal(SIGTERM, stop);
    signal(SIGINT, stop);
    signal(SIGHUP, stop);
    pid_t child = fork();
    if (child < 0) return 125;
    if (!child) {
        setpgid(0,0);
        signal(SIGTERM, SIG_DFL);
        signal(SIGINT, SIG_DFL);
        signal(SIGHUP, SIG_DFL);
        argv[0] = "/usr/bin/ssh";
        execv(argv[0], argv);
        perror("ssh");
        _exit(125);
    }
    setpgid(child,child);
    int status;
    time_t deadline = 0;
    for (;;) {
        pid_t rc = waitpid(child, &status, WNOHANG);
        if (rc == child) break;
        if (rc < 0 && errno != EINTR) return 125;
        if (stopping || getppid() != parent) {
            struct timespec now;
            clock_gettime(CLOCK_MONOTONIC, &now);
            if (!deadline) {
                kill(-child, SIGTERM);
                deadline = now.tv_sec + 3;
            } else if (now.tv_sec >= deadline) kill(-child, SIGKILL);
        }
        usleep(100000);
    }
    if (getppid() != parent) {
        const char *path = getenv("TG_FOLDER");
        if (path && !strncmp(path,"/tmp/tg-",8) && !strchr(path+8,'/')) {
            int dir = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
            if (dir >= 0) {
                unlinkat(dir,"s",0);
                unlinkat(dir,"asking",0);
                unlinkat(dir,"cancelled",0);
                close(dir);
                rmdir(path);
            }
        }
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
