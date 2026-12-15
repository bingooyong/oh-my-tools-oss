#include <arpa/inet.h>
#include <libproc.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/socket.h>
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

/* Finite, owned-only listener fixture. Teardown is cooperative via a private
 * release file; tests need not send a signal just to clean up. No port 3080. */
static int open_listener(unsigned short requested, unsigned short *actual) {
  int descriptor = socket(AF_INET, SOCK_STREAM, 0);
  if (descriptor < 0) return -1;
  int enabled = 1;
  setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &enabled, sizeof(enabled));
  struct sockaddr_in address = {0};
  address.sin_len = sizeof(address);
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  address.sin_port = htons(requested);
  socklen_t length = sizeof(address);
  if (bind(descriptor, (struct sockaddr *)&address, sizeof(address)) != 0 ||
      listen(descriptor, 4) != 0 ||
      getsockname(descriptor, (struct sockaddr *)&address, &length) != 0) {
    close(descriptor);
    return -1;
  }
  *actual = ntohs(address.sin_port);
  return descriptor;
}

static int port_listener(int argc, char *argv[]) {
  if (argc != 7 || (strcmp(argv[4], "normal") != 0 && strcmp(argv[4], "ignore") != 0)) return 64;
  char *port_end = NULL;
  char *time_end = NULL;
  long requested = strtol(argv[5], &port_end, 10);
  long lifetime = strtol(argv[6], &time_end, 10);
  if (argv[5][0] == '\0' || *port_end != '\0' || requested < 0 || requested > 65535 ||
      requested == 3080 || argv[6][0] == '\0' || *time_end != '\0' ||
      lifetime < 100 || lifetime > 30000) return 64;
  signal(SIGTERM, strcmp(argv[4], "ignore") == 0 ? SIG_IGN : terminate_handler);
  unsigned short first_port = 0, second_port = 0;
  int first = open_listener((unsigned short)requested, &first_port);
  int second = open_listener(0, &second_port);
  if (first < 0 || second < 0 || first_port == 3080 || second_port == 3080) {
    if (first >= 0) close(first);
    if (second >= 0) close(second);
    return 70;
  }
  struct proc_bsdinfo info = {0};
  if (proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) return 70;
  FILE *marker = fopen(argv[2], "wx");
  if (marker == NULL) return 70;
  fprintf(marker,
          "{\"pid\":%d,\"realUID\":%u,\"effectiveUID\":%u,"
          "\"startSeconds\":%llu,\"startMicroseconds\":%llu,"
          "\"port\":%u,\"secondPort\":%u}\n",
          getpid(), info.pbi_ruid, info.pbi_uid,
          (unsigned long long)info.pbi_start_tvsec, (unsigned long long)info.pbi_start_tvusec,
          first_port, second_port);
  if (fclose(marker) != 0) return 70;
  for (long elapsed = 0; elapsed < lifetime && !should_exit; elapsed += 10) {
    if (access(argv[3], F_OK) == 0) break;
    usleep(10000);
  }
  close(first);
  close(second);
  return 0;
}

int main(int argc, char *argv[]) {
  if (argc < 2) return 64;

  if (strcmp(argv[1], "port-listen") == 0) return port_listener(argc, argv);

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
    if (argc != 5) return 64;
    pid_t child = fork();
    if (child < 0) return 70;
    if (child == 0) {
      // Hold the inherited pipes until the test has inspected the parent result.
      // A finite deadline also covers cancellation or failure in the test.
      for (size_t index = 0; index < 800; index++) {
        if (access(argv[3], F_OK) == 0) {
          FILE *marker = fopen(argv[4], "w");
          if (marker == NULL) _exit(70);
          _exit(fclose(marker) == 0 ? 0 : 70);
        }
        usleep(10 * 1000);
      }
      _exit(70);
    }
    signal(SIGTERM, terminate_handler);
    FILE *ready = fopen(argv[2], "w");
    if (ready == NULL || fclose(ready) != 0) return 70;
    for (size_t index = 0; index < 500 && !should_exit; index++) usleep(10 * 1000);
    return 0;
  }

  return 64;
}
