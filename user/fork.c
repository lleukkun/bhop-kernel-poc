/* fork: a child gets a copy of the parent's memory. The child changes a
 * variable and ends with a status, which the parent waits for; the
 * parent's variable is as it was. */
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static int counter = 1;

int main(void)
{
    char *heap = malloc(64);
    snprintf(heap, 64, "parent's");
    pid_t pid = fork();
    if (pid < 0) {
        perror("fork");
        return 1;
    }
    if (pid == 0) {
        counter = 100;
        snprintf(heap, 64, "child's");
        printf("child %d of %d: counter %d, heap \"%s\"\n", (int)getpid(), (int)getppid(), counter, heap);
        fflush(stdout);
        _exit(7);
    }
    int status = 0;
    if (waitpid(pid, &status, 0) != pid) {
        perror("waitpid");
        return 1;
    }
    printf("parent %d: child %d exited with %d; counter %d, heap \"%s\"\n",
           (int)getpid(), (int)pid, WEXITSTATUS(status), counter, heap);
    return 0;
}
