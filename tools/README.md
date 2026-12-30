# ffmpeg

`ffmpeg` in this folder is ffmpeg 7.1 for Apple silicon with x265, taken unchanged from the package imageio-ffmpeg 0.7.0 on PyPI
(sha256 6d175a4743ca50256e89a8cdd731100f9cee33bd79aeea46894d209410dc6617). MangoFrame runs it as a program of its own, only to
make a recording smaller when one asks for that.

It is licensed under the GNU General Public License, version 2 or later: https://www.gnu.org/licenses/old-licenses/gpl-2.0.html
Its source: https://ffmpeg.org/releases/ffmpeg-7.1.tar.xz and, for x265, https://bitbucket.org/multicoreware/x265_git
The package it was taken from: https://pypi.org/project/imageio-ffmpeg/0.7.0/

It is not in Git. To get it again:

    pip download imageio-ffmpeg==0.7.0 --no-deps --platform macosx_11_0_arm64 --only-binary=:all:

and copy `imageio_ffmpeg/binaries/ffmpeg-macos-aarch64-v7.1` out of the wheel to `tools/ffmpeg`.
