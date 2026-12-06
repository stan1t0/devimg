#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void)
{
    char *buf = malloc(32);
    if (buf == NULL)
        return 1;
    strcpy(buf, "devimg ok");
    puts(buf);
    free(buf);
    return 0;
}
