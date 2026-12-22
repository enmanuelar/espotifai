require 'async'
require 'async/http/endpoint'
require 'async/websocket/client'
require 'json'

class Soloist
  attr_accessor :connection

  def initialize(url)
    Async do |task|
      endpoint = Async::HTTP::Endpoint.parse(url)

      puts "Connected to #{url}"
      Async::WebSocket::Client.connect(endpoint) do |connection|
        puts "Connected. Write a message and press enter (or '/exit' to close)."

        # Tarea 1: Escuchar mensajes entrantes del servidor sin bloquear la terminal
        reader = task.async do
          while (message = connection.read)
            # message.buffer contiene el texto o datos recibidos
            print "\r\e[K" # Limpia la línea actual de la terminal
            puts "< #{message.buffer}"
            print 'espotifai> '
          end
        rescue EOFError, Async::Stop
          # El servidor cerró la conexión o la tarea se detuvo
        end

        # Captura Ctrl+C para cerrar el socket limpiamente
        trap('INT') do
          puts "\nClosing connection..."
          stop
          reader.stop
          connection.close
          exit
        end

        # Tarea 2: Leer entrada del usuario desde STDIN
        loop do
          print 'espotifai> '
          line = $stdin.gets&.chomp
          break if line.nil? || line == '/exit'
          next if line.empty?

          # Puedes enviar texto plano o JSON serializado:
          # payload = JSON.generate({ type: 'chat', text: line })
        end
      end

      reader.stop
      connection.close
      puts 'Disconected.'
    end
  end

  def pause; end

  def play
    line = { "type": 'command', "command": 'play' }
    connection.write(line)
    connection.flush
  end

  def stop
    line = { "type": 'command', "command": 'stop' }
    connection.write(line)
    connection.flush
  end
end
