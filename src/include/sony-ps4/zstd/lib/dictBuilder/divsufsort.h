
#ifndef _DIVSUFSORT_H
#define _DIVSUFSORT_H 1


int
divsufsort(const unsigned char *T, int *SA, int n, int openMP);

int
divbwt(const unsigned char *T, unsigned char *U, int *A, int n, unsigned char * num_indexes, int * indexes, int openMP);

#endif
