# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  lib,
  stdenv,
  fetchFromGitHub,
  pkg-config,
  SDL2,
  SDL2_image,
  SDL2_ttf,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "gaming-kit-tools";
  version = "unstable-2018-06-25";

  src = fetchFromGitHub {
    owner = "AreaScout";
    repo = "Gaming-Kit-Tools";
    rev = "2e46909dbc224fa27a614acf42506b350ac8bd4e";
    hash = "sha256-eBej7tnFXn5/TMWjebG78b5CplXPz9DG8KLGVaQq7sI=";
  };

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [
    SDL2
    SDL2_image
    SDL2_ttf
  ];

  postPatch = ''
    # Add missing csignal include for modern GCC
    sed -i '1i#include <csignal>' show_info.cpp

    # Patch default font path to point directly to installed font in the Nix store
    substituteInPlace osd2fb.cpp \
      --replace-fail 'std::string filename = "";' 'std::string filename = "'"$out/share/fonts/truetype/DroidSans-Bold.ttf"'";'

    # Prevent gpio_button from exiting if executed as root when already initialized
    substituteInPlace gpio_button.cpp \
      --replace-fail 'if(access(USERSWITCH, F_OK) != -1) {
		if(getuid() == 0) {
			printf("Device tree entry is already set - exiting\n");
			exit(EXIT_SUCCESS);
		}
	} else {
		if(getuid() != 0) {
			printf("User has to be root to create gpio tree\n");
			exit(EXIT_FAILURE);
		}
		setup_gpio_pin();
		printf("All device tree entries created successfully - exiting\n");
		exit(EXIT_SUCCESS);
	}' 'if(access(USERSWITCH, F_OK) == -1) {
		if(getuid() != 0) {
			printf("User has to be root to create gpio tree\n");
			exit(EXIT_FAILURE);
		}
		setup_gpio_pin();
	}'
  '';

  buildPhase = ''
    runHook preBuild

    # Build binaries respecting cross-compilation environment ($CXX, $PKG_CONFIG)
    $CXX $CXXFLAGS -O2 -o gpio_button gpio_button.cpp $LDFLAGS
    $CXX $CXXFLAGS -O2 $($PKG_CONFIG --cflags --libs sdl2 SDL2_image) -o img2fb img2fb.cpp $LDFLAGS
    $CXX $CXXFLAGS -O2 $($PKG_CONFIG --cflags --libs sdl2 SDL2_ttf) -o show_info show_info.cpp $LDFLAGS
    $CXX $CXXFLAGS -O2 $($PKG_CONFIG --cflags --libs sdl2 SDL2_ttf) -o osd2fb osd2fb.cpp $LDFLAGS

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 -t $out/bin gpio_button img2fb show_info osd2fb
    install -Dm644 -t $out/share/fonts/truetype DroidSans-Bold.ttf

    runHook postInstall
  '';

  meta = with lib; {
    description = "Hardware control suite for ODROID-XU4 OGST N64 case LCD and power button";
    homepage = "https://github.com/AreaScout/Gaming-Kit-Tools";
    license = licenses.gpl3Plus;
    platforms = platforms.linux;
    maintainers = [ ];
    mainProgram = "show_info";
  };
})
