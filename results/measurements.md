# Leafline results

18 measured rounds per build. Times are medians in milliseconds. Lower is faster.

## The Wind in the Willows

| Build | First text | Text + PNG | Cached text | Page | Find | Inspect |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 14.057 | 66.614 | 12.670 | 0.540 | 0.929 | 62.697 |
| blood | 55.161 | 55.258 | 34.995 | 0.344 | 1.722 | 55.707 |
| rattle | 89.837 | 89.980 | 9.908 | 0.596 | 0.600 | 88.877 |
| assembly | 19.865 | 95.498 | 20.038 | 0.122 | 0.103 | 91.652 |
| frankensuite | 24.365 | 97.518 | 20.253 | 1.515 | 4.784 | 87.849 |
| rsuite | 13.063 | 60.703 | 11.713 | 0.432 | 0.411 | 57.479 |
| bsuite | 34.673 | 34.767 | 33.945 | 0.336 | 0.288 | 33.497 |
| rattlesuite | 89.404 | 89.578 | 9.962 | 0.476 | 1.190 | 88.036 |
| asuite | 7.928 | 33.929 | 6.666 | 0.100 | 0.093 | 29.929 |

## Moby-Dick

| Build | Open | Find 1 | Jump 1 | Find 2 | Jump 2 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 15.363 | 0.677 | 0.566 | 0.853 | 0.560 |
| blood | 19.980 | 3.464 | 0.194 | 3.704 | 0.211 |
| rattle | 13.201 | 1.769 | 5.067 | 2.035 | 4.874 |
| assembly | 17.733 | 0.098 | 1.790 | 0.109 | 3.192 |
| frankensuite | 23.332 | 9.190 | 1.555 | 0.757 | 1.704 |
| rsuite | 14.353 | 0.703 | 0.355 | 0.734 | 0.305 |
| bsuite | 19.479 | 0.602 | 0.170 | 1.508 | 0.188 |
| rattlesuite | 13.398 | 2.406 | 4.955 | 2.306 | 4.553 |
| asuite | 11.834 | 0.067 | 1.425 | 0.079 | 1.313 |

## The Tale of Peter Rabbit

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 15.546 | 3.895 | 1.140 | 0.501 | 18.124 |
| blood | 22.332 | 7.179 | 1.235 | 0.798 | 29.277 |
| rattle | 17.683 | 9.355 | 1.724 | 0.223 | 23.066 |
| assembly | 27.647 | 11.463 | 1.178 | 0.282 | 38.052 |
| frankensuite | 40.265 | 126.696 | 2.981 | 0.849 | 70.707 |
| rsuite | 14.755 | 3.734 | 1.176 | 0.530 | 16.824 |
| bsuite | 22.441 | 7.317 | 1.197 | 0.621 | 29.827 |
| rattlesuite | 17.740 | 8.670 | 1.712 | 0.202 | 22.460 |
| asuite | 14.583 | 5.120 | 0.803 | 0.390 | 17.080 |

## The Jungle Book

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 19.221 | 16.392 | 10.821 | 0.331 | 37.123 |
| blood | 37.149 | 20.488 | 18.141 | 0.790 | 69.380 |
| rattle | 26.248 | 29.527 | 24.817 | 0.150 | 63.693 |
| assembly | 31.923 | 47.570 | 36.528 | 5.019 | 108.934 |
| frankensuite | 45.124 | 184.368 | 171.736 | 0.801 | 198.395 |
| rsuite | 18.721 | 17.238 | 11.076 | 0.371 | 37.093 |
| bsuite | 36.743 | 20.678 | 18.103 | 0.924 | 70.005 |
| rattlesuite | 24.762 | 28.379 | 24.803 | 0.146 | 61.376 |
| asuite | 15.130 | 20.545 | 16.813 | 5.704 | 43.133 |

## Returning to a book

| Build | Bookmark | Save note | Reopen | Read notes |
| :--- | ---: | ---: | ---: | ---: |
| rust | 0.246 | 0.599 | 12.880 | 0.175 |
| blood | 0.196 | 0.337 | 35.516 | 0.136 |
| rattle | 0.413 | 0.301 | 9.567 | 0.100 |
| assembly | 0.100 | 0.106 | 19.896 | 0.194 |
| frankensuite | 1.182 | 1.495 | 19.307 | 0.327 |
| rsuite | 0.228 | 0.680 | 11.866 | 0.189 |
| bsuite | 0.259 | 0.337 | 33.626 | 0.127 |
| rattlesuite | 0.291 | 0.258 | 9.641 | 0.105 |
| asuite | 0.108 | 0.097 | 7.261 | 0.245 |

## First text and thumbnail ready, by block

The second block reverses the build order of the first.

| Build | Forward | Reverse |
| :--- | ---: | ---: |
| rust | 66.148 | 68.133 |
| blood | 54.259 | 56.440 |
| rattle | 89.379 | 93.193 |
| assembly | 95.329 | 96.319 |
| frankensuite | 96.710 | 105.308 |
| rsuite | 60.627 | 80.191 |
| bsuite | 33.982 | 35.683 |
| rattlesuite | 89.099 | 90.089 |
| asuite | 33.911 | 34.351 |

## Memory, file sizes and processor time

Memory values are in MiB. The shared files column counts whole mapped library files once per process. The CPU columns cover the whole interactive run, including saving state and exiting.

| Build | Executable | Shared files | Idle RSS | Idle PSS | Find RSS | Fresh CPU ms | Cached CPU ms |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 10.359 | 5.394 | 12.71 | 9.04 | 13.16 | 65.12 | 14.10 |
| blood | 3.530 | 18.411 | 31.27 | 25.52 | 31.27 | 56.22 | 37.27 |
| rattle | 1.043 | 0.000 | 5.75 | 5.75 | 5.75 | 89.83 | 9.95 |
| assembly | 0.147 | 78.338 | 21.10 | 7.66 | 21.10 | 93.85 | 22.35 |
| frankensuite | 56.890 | 3.747 | 40.97 | 38.32 | 43.38 | 97.39 | 28.22 |
| rsuite | 8.766 | 3.747 | 9.59 | 7.29 | 9.59 | 59.29 | 12.29 |
| bsuite | 3.526 | 18.411 | 31.22 | 25.50 | 31.22 | 35.17 | 34.78 |
| rattlesuite | 1.043 | 0.000 | 5.74 | 5.74 | 5.75 | 89.31 | 10.72 |
| asuite | 0.512 | 0.000 | 2.98 | 2.98 | 2.98 | 31.63 | 7.14 |

## Memory while viewing the enlarged image (MiB)

| Build | Rabbit RSS | Rabbit PSS | Jungle RSS | Jungle PSS |
| :--- | ---: | ---: | ---: | ---: |
| rust | 12.55 | 8.87 | 18.12 | 14.49 |
| blood | 16.15 | 10.33 | 33.27 | 27.50 |
| rattle | 12.62 | 12.62 | 34.20 | 34.20 |
| assembly | 21.67 | 7.98 | 28.27 | 14.58 |
| frankensuite | 47.35 | 44.69 | 65.08 | 62.43 |
| rsuite | 9.59 | 7.29 | 15.12 | 12.80 |
| bsuite | 16.10 | 10.29 | 33.29 | 27.50 |
| rattlesuite | 12.62 | 12.62 | 34.20 | 34.20 |
| asuite | 2.41 | 2.41 | 6.48 | 6.48 |

## How often did the second build win?

For each pair, compare the five-task totals within the same round. Negative percentages mean the second build finished faster. The range covers the middle half of the paired changes.

| Pair | Median change | Middle half | Wins |
| :--- | ---: | ---: | ---: |
| rust → frankensuite | +341.0% | +337.8% to +364.5% | 0/18 |
| rust → rsuite | -5.8% | -6.3% to +14.0% | 13/18 |
| frankensuite → rsuite | -78.6% | -78.7% to -78.3% | 18/18 |
| blood → bsuite | -12.2% | -13.3% to -8.7% | 16/18 |
| assembly → asuite | -55.0% | -55.5% to -53.9% | 18/18 |
| rattle → rattlesuite | -0.3% | -2.0% to +0.3% | 12/18 |
