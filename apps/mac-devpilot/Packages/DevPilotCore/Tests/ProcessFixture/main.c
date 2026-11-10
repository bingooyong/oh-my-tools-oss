#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static volatile sig_atomic_t should_exit = 0;

static void terminate_handler(int signal_number) {
  (void)signal_number;
  should_exit = 1;
}

static void write_repeated(FILE *stream, size_t count) {
  for (size_t index = 0; index < count; index++) {
    fputs("0123456789abcdef", stream);
  }
  fputc('\n', stream);
  fflush(stream);
}

int main(int argc, char *argv[]) {
  if (argc < 2) return 64;

  if (strcmp(argv[1], "echo") == 0) {
    char directory[4096];
    if (getcwd(directory, sizeof(directory)) == NULL) return 70;
    printf("cwd=%s\n", directory);
    printf("env=%s\n", getenv("PROCESS_FIXTURE_VALUE") ?: "<unset>");
    for (int index = 2; index < argc; index++) printf("argv[%d]=%s\n", index - 2, argv[index]);
    fflush(stdout);
    return 0;
  }

  if (strcmp(argv[1], "flood") == 0) {
    for (size_t index = 0; index < 4096; index++) {
      write_repeated(stdout, 16);
      write_repeated(stderr, 16);
    }
    return 0;
  }

  if (strcmp(argv[1], "exit") == 0) {
    fputs("synthetic nonzero\n", stderr);
    return 7;
  }

  if (strcmp(argv[1], "touch") == 0) {
    if (argc != 3) return 64;
    FILE *marker = fopen(argv[2], "w");
    if (marker == NULL) return 70;
    fputs("fixture started\n", marker);
    fclose(marker);
    return 0;
  }

  if (strcmp(argv[1], "hang") == 0) {
    signal(SIGTERM, terminate_handler);
    for (size_t index = 0; index < 500 && !should_exit; index++) usleep(10 * 1000);
    fputs("terminated\n", stderr);
    return 0;
  }

  if (strcmp(argv[1], "ignore-term") == 0) {
    signal(SIGTERM, SIG_IGN);
    usleep(250 * 1000);
    if (argc == 3) {
      FILE *marker = fopen(argv[2], "w");
      if (marker == NULL) return 70;
      fputs("fixture cleaned up\n", marker);
      fclose(marker);
    }
    return 0;
  }

  if (strcmp(argv[1], "inherited-pipe") == 0) {
    pid_t child = fork();
    if (child < 0) return 70;
    if (child == 0) {
      usleep(400 * 1000);
      fputs("late child output\n", stdout);
      fflush(stdout);
      _exit(0);
    }
    fputs("parent exited\n", stdout);
    fflush(stdout);
    return 0;
  }

  if (strcmp(argv[1], "term-parent-with-descendant") == 0) {
    if (argc != 3) return 64;
    pid_t child = fork();
    if (child < 0) return 70;
    if (child == 0) {
      usleep(200 * 1000);
      FILE *marker = fopen(argv[2], "w");
      if (marker != NULL) {
        fputs("descendant survived\n", marker);
        fclose(marker);
      }
      _exit(0);
    }
    signal(SIGTERM, terminate_handler);
    for (size_t index = 0; index < 500 && !should_exit; index++) usleep(10 * 1000);
    return 0;
  }

  return 64;
}
