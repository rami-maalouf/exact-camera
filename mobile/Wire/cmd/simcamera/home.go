package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"io"
	"log"
	"net"
	"strconv"

	"golang.org/x/crypto/ssh"
)

// only the separate simulator executable runs this fixture. a new host key
// on each launch lets tests replace the camera without changing its address.
func startHome() error {
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		return err
	}
	config := &ssh.ServerConfig{
		KeyboardInteractiveCallback: func(client ssh.ConnMetadata, challenge ssh.KeyboardInteractiveChallenge) (*ssh.Permissions, error) {
			log.Print("fixture authentication requested")
			answer, err := challenge("test body", "", []string{"password"}, []bool{false})
			if err != nil || client.User() != "fixture" || len(answer) != 1 || answer[0] != "camera-test" {
				return nil, errors.New("fixture sign-in rejected")
			}
			return nil, nil
		},
	}
	config.AddHostKey(signer)
	listener, err := net.Listen("tcp4", "127.0.0.1:15742")
	if err != nil {
		return err
	}
	log.Printf("simulator fingerprint %s", ssh.FingerprintSHA256(signer.PublicKey()))
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go homeSession(conn, config)
		}
	}()
	return nil
}

func homeSession(raw net.Conn, config *ssh.ServerConfig) {
	defer raw.Close()
	session, channels, requests, err := ssh.NewServerConn(raw, config)
	if err != nil {
		return
	}
	defer session.Close()
	go ssh.DiscardRequests(requests)
	for channel := range channels {
		var target struct {
			Host       string
			Port       uint32
			Origin     string
			OriginPort uint32
		}
		if channel.ChannelType() != "direct-tcpip" || ssh.Unmarshal(channel.ExtraData(), &target) != nil ||
			target.Host != "localhost" || (target.Port != 15740 && target.Port != 60152) {
			channel.Reject(ssh.Prohibited, "only fixture ports")
			continue
		}
		local, err := net.Dial("tcp4", "127.0.0.1:"+strconv.Itoa(int(target.Port)))
		if err != nil {
			channel.Reject(ssh.ConnectionFailed, "fixture offline")
			continue
		}
		stream, reqs, err := channel.Accept()
		if err != nil {
			local.Close()
			continue
		}
		go ssh.DiscardRequests(reqs)
		go func() { io.Copy(local, stream); local.Close() }()
		go func() { io.Copy(stream, local); stream.Close() }()
	}
}
