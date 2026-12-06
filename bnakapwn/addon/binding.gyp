{
  "targets": [
    {
      "target_name": "canon",
      "sources": [ "canon.c" ],
      "cflags": [ "-O1", "-g", "-fno-stack-protector", "-Wall", "-Wextra", "-fno-omit-frame-pointer" ],
      "cflags_c": [ "-std=c11" ],
      "ldflags": [ "-Wl,-z,relro", "-Wl,-z,now" ]
    }
  ]
}
