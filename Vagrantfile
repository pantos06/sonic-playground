# -*- mode: ruby -*-
# vi: set ft=ruby :

# All Vagrant configuration is done below. The "2" in Vagrant.configure
# configures the configuration version (we support older styles for
# backwards compatibility). Please don't change it unless you know what
# you're doing.
Vagrant.configure("2") do |config|
  # The most common configuration options are documented and commented below.
  # For a complete reference, please see the online documentation at
  # https://docs.vagrantup.com.

  # Every Vagrant development environment requires a box. You can search for
  # boxes at https://vagrantcloud.com/search.
  # config.vm.box = "base"
  #config.vm.box = "ubuntu/focal64"
  config.vm.box = "bento/ubuntu-24.04"
  
  config.ssh.insert_key = false

  config.disksize.size = '12GB'
  config.vm.hostname = "sonic-playground"
  config.vm.define "sonic-playground"
  #config.ssh.username = "vagrant"
  
  # Disable automatic box update checking. If you disable this, then
  # boxes will only be checked for updates when the user runs
  # `vagrant box outdated`. This is not recommended.
  # config.vm.box_check_update = false

  # Create a forwarded port mapping which allows access to a specific port
  # within the machine from a port on the host machine. In the example below,
  # accessing "localhost:8080" will access port 80 on the guest machine.
  # NOTE: This will enable public access to the opened port
  # config.vm.network "forwarded_port", guest: 80, host: 8080

  # Create a forwarded port mapping which allows access to a specific port
  # within the machine from a port on the host machine and only allow access
  # via 127.0.0.1 to disable public access
  # config.vm.network "forwarded_port", guest: 80, host: 8080, host_ip: "127.0.0.1"
  config.vm.network "forwarded_port",
	  guest: 22, host: 2220,
	  id: "ssh", auto_correct: false
  config.vm.network "forwarded_port", guest: 8080, host: 8080, host_ip: "0.0.0.0"
  #config.vm.network "forwarded_port", guest: 4200, host: 4200, host_ip: "0.0.0.0" # Sonic Virtual Car App
  #config.vm.network "forwarded_port", guest: 4222, host: 4222, host_ip: "0.0.0.0" # Sonic Mobile Vehicle App
  #config.vm.network "forwarded_port", guest: 4333, host: 4333, host_ip: "0.0.0.0" # Sonic EdgeConnect App
  #config.vm.network "forwarded_port", guest: 3000, host: 3000, host_ip: "0.0.0.0" # Sonic Service Management HTTP
  #config.vm.network "forwarded_port", guest: 4401, host: 4401, host_ip: "0.0.0.0" # Sonic Service Management WS
  #config.vm.network "forwarded_port", guest: 5500, host: 5500, host_ip: "0.0.0.0" # Sonic CUBE 
  #config.vm.network "forwarded_port", guest: 3001, host: 3001, host_ip: "0.0.0.0" # Sonic AOUTH Server
  #config.vm.network "forwarded_port", guest: 5000, host: 5000, host_ip: "0.0.0.0" # Sonic Registry
  #config.vm.network "forwarded_port", guest: 3500, host: 3500, host_ip: "0.0.0.0" # Car Control Interface
  #config.vm.network "forwarded_port", guest: 3003, host: 3003, host_ip: "0.0.0.0" # Sonic Connected Vehicle Platform (SCVP)
  #config.vm.network "forwarded_port", guest: 5432, host: 5432, host_ip: "0.0.0.0" # Postgres Database

  # Create a private network, which allows host-only access to the machine
  # using a specific IP.
  # config.vm.network "private_network", ip: "192.168.33.10"

  # Create a public network, which generally matched to bridged network.
  # Bridged networks make the machine appear as another physical device on
  # your network.
  # config.vm.network "public_network"

  # Share an additional folder to the guest VM. The first argument is
  # the path on the host to the actual folder. The second argument is
  # the path on the guest to mount the folder. And the optional third
  # argument is a set of non-required options.
  # config.vm.synced_folder "../data", "/vagrant_data"
  # Shared folder in repository with write permissions for both Windows and Linux
  config.vm.synced_folder "./shared", "/vagrant_iot_shared", 
    create: true,
    owner: "vagrant",
    group: "vagrant",
    mount_options: ["dmode=775", "fmode=664"]

  # Project root synced for staged LXC build (Stage 1-3 scripts need lxc/, lib/)
  config.vm.synced_folder ".", "/vagrant_sonic",
    create: true,
    owner: "vagrant",
    group: "vagrant",
    mount_options: ["dmode=775", "fmode=664"]

  # Disable the default share of the current code directory.
  #config.vm.synced_folder ".", "/vagrant", disabled: true

  # Provider-specific configuration so you can fine-tune various
  # backing providers for Vagrant. These expose provider-specific options.
  # Example for VirtualBox:
  #
  config.vm.provider "virtualbox" do |vb|
  # Ensures that when Vagrant boots the VirtualBox nested VT-y/AMD-V is enable

    # Enable nested hardware virtualization (required for running LXC containers or other virtualization inside the VM)
    vb.customize ["modifyvm", :id, "--nested-hw-virt", "on"]
    # Display the VirtualBox GUI when booting the machine
    vb.gui = false
    #
    vb.cpus = 6
    # Customize the amount of memory on the VM (16GB for 12-15 LXC containers):
    vb.memory = "16384"
	  vb.name = "sonic-playground"
    
  end
  #
  # View the documentation for the provider you are using for more
  # information on available options.

  # Enable provisioning with a shell script. Additional provisioners such as
  # Ansible, Chef, Docker, Puppet and Salt are also available. Please see the
  # documentation for more information about their specific syntax and use.
  # config.vm.provision "shell", inline: <<-SHELL
  #   apt-get update
  #   apt-get install -y apache2
  # SHELL
  
  # Stage 1: Build LXC containers (vagrant up). Stages 2-3 run manually from VM.
  config.vm.provision "shell", path: "scripts/stage1_build_lxc.sh"
  #config.ssh.username = "ppantos"
  #config.ssh.private_key_path = ["C:/Dev/sonic_vm/new_keys/pantos1"]
  
end
