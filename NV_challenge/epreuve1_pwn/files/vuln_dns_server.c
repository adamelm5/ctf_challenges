/* Challenge DNS: format string + stack overflow -> ret2system. */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <sys/socket.h>

__attribute__((naked, used)) void pop_rdi_gadget(void) {
    asm volatile("pop %rdi; ret");
}

void process_dns_packet(int sockfd, struct sockaddr_in *client_addr, socklen_t client_len, char *response, int len) {
    char buffer[64];
    char out_buf[1024];
    int out_len = 0;

    unsigned long canary;
    asm volatile("movq -8(%%rbp), %0" : "=r"(canary));

    if (len >= 2 && len < 64) {
        out_len = snprintf(out_buf, sizeof(out_buf),
                           "LEAK1:%p LEAK2:%p LEAK3:%p\n",
                           (void*)&process_dns_packet,
                           (void*)canary,
                           (void*)response);
        sendto(sockfd, out_buf, out_len, 0,
               (struct sockaddr *)client_addr, client_len);
        return;
    }

    // FAILLE 2 : Buffer Overflow
    memcpy(buffer, response, len);

    char *done_msg = "[*] Operation completed.\n";
    sendto(sockfd, done_msg, strlen(done_msg), 0, (struct sockaddr *)client_addr, client_len);
}

int main(int argc, char **argv) {
    setbuf(stdout, NULL);
    if (argc > 99) {
        system("true");
    }
    int sockfd;
    struct sockaddr_in server_addr, client_addr;
    char buffer[4096];
    socklen_t client_len = sizeof(client_addr);

    sockfd = socket(AF_INET, SOCK_DGRAM, 0);
    memset(&server_addr, 0, sizeof(server_addr));
    server_addr.sin_family = AF_INET;
    server_addr.sin_addr.s_addr = INADDR_ANY;
    server_addr.sin_port = htons(53);

    bind(sockfd, (const struct sockaddr *)&server_addr, sizeof(server_addr));

    while (1) {
        int n = recvfrom(sockfd, (char *)buffer, 4096, MSG_WAITALL, (struct sockaddr *) &client_addr, &client_len);
        if (n > 0) {
            if (n < 4096) {
                buffer[n] = '\0';
            } else {
                buffer[4095] = '\0';
            }
            process_dns_packet(sockfd, &client_addr, client_len, buffer, n);
        }
    }
    close(sockfd);
    return 0;
}
